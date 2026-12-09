import { recordBillingPayment } from '../billing-payments.util';
import { Controller, Post, Req, Res, HttpStatus, Logger } from '@nestjs/common';
import type { RawBodyRequest } from '@nestjs/common';
import { createHmac, timingSafeEqual } from 'node:crypto';
import * as express from 'express';
import Stripe from 'stripe';
import { PrismaService } from '../../prisma/prisma.service';
import { ownedAccountId } from '../owned-account.util';
import { AiCreditsService } from '../../ai/credits/ai-credits.service';
import { expectedAmountPaise, isBillingCycle } from '../razorpay-payment.util';
import { AutopayService } from '../services/autopay.service';

/**
 * Gateway statuses that mean "the customer is paying / entitled", and the
 * explicit non-active mapping of everything else. An unknown status must
 * NOT fall through to `active`: Razorpay halted/paused/expired and Stripe
 * unpaid/paused/incomplete_expired used to grant access.
 * Returns null for an unknown status (caller: no change + error log).
 */
export function mapRazorpaySubscriptionStatus(
  s: unknown,
): 'active' | 'cancelled' | 'past_due' | 'expired' | null {
  switch (s) {
    case 'active':
    case 'completed':
      return 'active';
    case 'cancelled':
      return 'cancelled';
    case 'pending':
    case 'halted':
    case 'paused':
      return 'past_due';
    case 'expired':
      return 'expired';
    default:
      return null;
  }
}

export function mapStripeSubscriptionStatus(
  s: unknown,
): 'active' | 'trial' | 'cancelled' | 'past_due' | 'expired' | null {
  switch (s) {
    case 'active':
      return 'active';
    case 'trialing':
      return 'trial';
    case 'canceled':
      return 'cancelled';
    case 'past_due':
    case 'unpaid':
    case 'paused':
      return 'past_due';
    case 'incomplete':
    case 'incomplete_expired':
      return 'expired';
    default:
      return null;
  }
}

/** A gateway field as a non-empty string, or null (payloads are untyped JSON). */
function textOf(v: unknown): string | null {
  return typeof v === 'string' && v
    ? v
    : typeof v === 'number'
      ? String(v)
      : null;
}

@Controller('webhooks')
export class SubscriptionWebhooksController {
  private readonly logger = new Logger(SubscriptionWebhooksController.name);

  constructor(
    private readonly prisma: PrismaService,
    private readonly aiCredits: AiCreditsService,
    private readonly autopay: AutopayService,
  ) {}

  /**
   * POST /api/webhooks/razorpay
   * Handles Razorpay webhook events (payment, subscription lifecycle).
   */
  @Post('razorpay')
  async handleRazorpayWebhook(
    @Req() req: RawBodyRequest<express.Request>,
    @Res() res: express.Response,
  ) {
    const signature = req.headers['x-razorpay-signature'] as string | undefined;
    const webhookSecret = process.env.RAZORPAY_WEBHOOK_SECRET || '';

    // FAIL CLOSED: with no secret configured the signature check used to be
    // skipped, so anyone could POST a forged "payment captured".
    if (!webhookSecret) {
      this.logger.error(
        'Razorpay webhook: RAZORPAY_WEBHOOK_SECRET is not configured; refusing',
      );
      return res
        .status(HttpStatus.SERVICE_UNAVAILABLE)
        .json({ error: 'Webhook not configured' });
    }

    if (!signature) {
      this.logger.warn('Razorpay webhook: Missing x-razorpay-signature');
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'Missing signature' });
    }

    const rawBody = req.rawBody ?? Buffer.from('');
    const bodyStr = rawBody.toString('utf8');

    // Verify webhook signature with timingSafeEqual
    {
      const expected = createHmac('sha256', webhookSecret)
        .update(bodyStr)
        .digest('hex');
      const sigBuf = Buffer.from(signature);
      const expBuf = Buffer.from(expected);
      const isValid =
        sigBuf.length === expBuf.length && timingSafeEqual(sigBuf, expBuf);

      if (!isValid) {
        this.logger.warn('Razorpay webhook signature verification failed');
        return res
          .status(HttpStatus.BAD_REQUEST)
          .json({ error: 'Invalid signature' });
      }
    }

    try {
      const event = JSON.parse(bodyStr);
      this.logger.log(`Received Razorpay webhook event: ${event.event}`);

      switch (event.event) {
        // payment.authorized is NOT money: the card is held, not charged,
        // and an uncaptured authorization auto-refunds. Captured only.
        case 'payment.captured':
        case 'order.paid': {
          const paymentEntity = event.payload.payment?.entity;
          const orderEntity = event.payload.order?.entity;
          const payment = paymentEntity || orderEntity;
          const notes = payment?.notes ?? orderEntity?.notes;

          if (paymentEntity && paymentEntity.status !== 'captured') {
            this.logger.warn(
              `Razorpay webhook: ignoring payment ${paymentEntity.id} with status ${paymentEntity.status}`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }
          if (!paymentEntity && orderEntity && orderEntity.status !== 'paid') {
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // An AI credit top-up is a one-time payment on the same
          // webhook as plan payments, told apart by the `kind` note we
          // set when creating the order. It must be handled BEFORE the
          // plan-metadata check below, which would otherwise dismiss it
          // as a malformed subscription payment and drop the credits on
          // the floor for anyone who closed the tab.
          // A mandate's renewal also raises payment.captured / order.paid.
          // `subscription.charged` is its one writer (it knows the period
          // Razorpay billed); applying it here too would compute a second,
          // slightly different period from "now".
          if (notes?.kind === 'plan_autopay' || paymentEntity?.invoice_id) {
            return res.status(HttpStatus.OK).json({ received: true });
          }

          if (notes?.kind === 'ai_credits') {
            const gatewayOrderId = payment.order_id || payment.id;
            const credited = await this.aiCredits.creditByGatewayOrderId(
              gatewayOrderId,
              payment.id,
            );
            this.logger.log(
              credited
                ? `AI credits granted for Razorpay order ${gatewayOrderId}`
                : `Razorpay webhook: no AI credit order for ${gatewayOrderId}`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          if (
            !notes ||
            !notes.userId ||
            !notes.planName ||
            !notes.billingCycle
          ) {
            this.logger.error(
              'Razorpay webhook: Missing metadata in payment/order',
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          const { planName, billingCycle } = notes;

          if (!isBillingCycle(billingCycle)) {
            this.logger.error(
              `Razorpay webhook: invalid billing cycle ${String(billingCycle)}`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // Get plan ID
          const plan = await this.prisma.subscription_plans.findUnique({
            where: { name: planName },
            select: {
              id: true,
              trial_days: true,
              price_monthly: true,
              price_yearly: true,
            },
          });

          if (!plan) {
            this.logger.error(`Razorpay webhook: Plan not found: ${planName}`);
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // The amount actually charged must be the plan's current price.
          const paidAmount = Number(
            paymentEntity?.amount ?? orderEntity?.amount_paid,
          );
          if (paidAmount !== expectedAmountPaise(plan, billingCycle)) {
            this.logger.error(
              `Razorpay webhook: amount ${paidAmount} does not match ${planName}/${billingCycle}; ignoring`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // The write targets the workspace OWNER's row. notes.userId is who
          // created the order; it must still own a workspace.
          const userId = String(notes.userId);
          const ownedId = await ownedAccountId(this.prisma, userId);
          if (!ownedId) {
            this.logger.error(
              `Razorpay webhook: user ${userId} owns no workspace; ignoring`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // Receipt first (idempotent): if confirm-payment already applied
          // the period below, the history still gets its one row.
          const periodFrom = new Date();
          const periodTo = new Date(periodFrom);
          periodTo.setMonth(
            periodTo.getMonth() + (billingCycle === 'yearly' ? 12 : 1),
          );
          const pe = (paymentEntity ?? {}) as Record<string, unknown>;
          const oe = (orderEntity ?? {}) as Record<string, unknown>;
          const pm = (payment ?? {}) as Record<string, unknown>;
          await recordBillingPayment(this.prisma, {
            accountId: ownedId,
            payerUserId: userId,
            gateway: 'razorpay',
            paymentId: textOf(pe.id) ?? textOf(pm.id) ?? '',
            orderId: textOf(pm.order_id) ?? textOf(oe.id),
            planId: plan.id,
            planName: textOf(planName),
            billingCycle,
            amountMinor: paidAmount,
            currency: textOf(pe.currency) ?? textOf(oe.currency),
            periodStart: periodFrom,
            periodEnd: periodTo,
          });

          // Idempotent on the order id: confirm-payment (or an earlier
          // delivery) already applied this payment.
          const orderRef = payment.order_id || payment.id;
          const current = await this.prisma.user_subscriptions.findUnique({
            where: { user_id: userId },
            select: { razorpay_subscription_id: true, status: true },
          });
          if (
            current?.razorpay_subscription_id === orderRef &&
            current?.status === 'active'
          ) {
            return res.status(HttpStatus.OK).json({ received: true });
          }

          /**
           * ⚠️ MONEY ARRIVED, SO THE STATUS IS `active`. FULL STOP.
           *
           * This block used to run the same status maths as a plan CHANGE:
           * grant a trial if the workspace had not used one, otherwise carry
           * the old window forward and land `expired` if it had lapsed. On a
           * plan change with no money involved that is right. Here it was
           * catastrophic, twice over:
           *
           *   - A lapsed customer paying to get back in was set straight
           *     back to `expired` by their own successful payment — and this
           *     webhook lands seconds AFTER the browser's confirm-payment,
           *     so it overwrote the `active` that had just let them in. Pay,
           *     get in, get thrown out.
           *   - A first-time payer with no trial yet was marked `trial` with
           *     a fresh 15-day window, so the subscription sweep expired
           *     them a fortnight after they paid, and MRR never counted
           *     them.
           *
           * Neither trial column is written here at all: they are the record
           * of whatever trial this workspace already had, and paying does
           * not change that history. `trial_granted_at` is likewise left
           * alone — this path no longer grants a trial, so it has no latch
           * to set.
           */
          const now = new Date();
          const periodEnd = new Date(now);
          periodEnd.setMonth(
            periodEnd.getMonth() + (billingCycle === 'yearly' ? 12 : 1),
          );

          const paid = {
            plan_id: plan.id,
            status: 'active' as const,
            billing_cycle: billingCycle,
            current_period_start: now,
            current_period_end: periodEnd,
            cancel_at_period_end: false,
            razorpay_subscription_id: payment.order_id || payment.id,
            payment_method: 'razorpay' as const,
          };

          await this.prisma.user_subscriptions.upsert({
            where: { user_id: userId },
            // Only the create branch mentions the trial columns, and only to
            // say there was no trial: there is no history to preserve.
            create: {
              user_id: userId,
              trial_start_at: null,
              trial_end_at: null,
              ...paid,
            },
            update: paid,
          });

          this.logger.log(`Razorpay payment recorded for user: ${userId}`);
          break;
        }

        /**
         * Autopay mandates (migration 111). Everything about a recurring
         * subscription lives in AutopayService, keyed by the mandate id WE
         * stored — never by `notes.userId` alone.
         *
         * The handlers that used to sit here looked rows up by
         * `razorpay_subscription_id` and granted a TRIAL on activation.
         * Nothing ever created a Razorpay subscription, so they never ran;
         * now that something does, a paying mandate must never be marked
         * `trial`, and a cancelled mandate must not take away a period that
         * was already paid for (they wiped it to `cancelled` immediately).
         */
        case 'subscription.authenticated':
        case 'subscription.activated':
        case 'subscription.charged':
        case 'subscription.pending':
        case 'subscription.halted':
        case 'subscription.paused':
        case 'subscription.resumed':
        case 'subscription.cancelled':
        case 'subscription.completed':
        case 'subscription.expired':
        case 'subscription.updated':
        case 'invoice.payment_failed':
          await this.autopay.handleWebhook(event.event, event.payload);
          break;

        default:
          this.logger.log(`Unhandled Razorpay event: ${event.event}`);
      }

      return res.status(HttpStatus.OK).json({ received: true });
    } catch (error) {
      this.logger.error('Razorpay webhook handler error', error);
      return res
        .status(HttpStatus.INTERNAL_SERVER_ERROR)
        .json({ error: 'Webhook handler failed' });
    }
  }

  /**
   * POST /api/webhooks/stripe
   * Handles Stripe webhook events (payment, subscription lifecycle).
   */
  @Post('stripe')
  async handleStripeWebhook(
    @Req() req: RawBodyRequest<express.Request>,
    @Res() res: express.Response,
  ) {
    const signature = req.headers['stripe-signature'] as string | undefined;
    const webhookSecret = process.env.STRIPE_WEBHOOK_SECRET || '';
    const stripeSecretKey = process.env.STRIPE_SECRET_KEY || '';

    // FAIL CLOSED: an empty secret passed to constructEvent verifies
    // signatures made with an empty key, i.e. forgeable by anyone.
    if (!webhookSecret) {
      this.logger.error(
        'Stripe webhook: STRIPE_WEBHOOK_SECRET is not configured; refusing',
      );
      return res
        .status(HttpStatus.SERVICE_UNAVAILABLE)
        .json({ error: 'Webhook not configured' });
    }

    if (!signature) {
      this.logger.warn('Stripe webhook: Missing stripe-signature');
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'Missing signature' });
    }

    if (!stripeSecretKey) {
      this.logger.error('Stripe webhook: Stripe secret key is not configured');
      return res
        .status(HttpStatus.INTERNAL_SERVER_ERROR)
        .json({ error: 'Stripe not configured' });
    }

    const stripe = new Stripe(stripeSecretKey);
    const rawBody = req.rawBody ?? Buffer.from('');

    let event: Stripe.Event;
    try {
      event = stripe.webhooks.constructEvent(rawBody, signature, webhookSecret);
    } catch (err: any) {
      this.logger.warn(
        `Stripe webhook signature verification failed: ${err.message}`,
      );
      return res
        .status(HttpStatus.BAD_REQUEST)
        .json({ error: 'Invalid signature' });
    }

    try {
      this.logger.log(`Received Stripe webhook event: ${event.type}`);

      switch (event.type) {
        case 'checkout.session.completed': {
          const session = event.data.object;
          const userId = session.metadata?.userId;
          const planName = session.metadata?.planName;
          const billingCycle = session.metadata?.billingCycle;

          if (session.payment_status === 'unpaid') {
            this.logger.warn('Stripe webhook: checkout session is unpaid');
            return res.status(HttpStatus.OK).json({ received: true });
          }

          if (!userId || !planName || !billingCycle) {
            this.logger.error(
              'Stripe webhook: Missing metadata in checkout session',
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // Get plan ID
          const plan = await this.prisma.subscription_plans.findUnique({
            where: { name: planName },
            select: { id: true, trial_days: true },
          });

          if (!plan) {
            this.logger.error(`Stripe webhook: Plan not found: ${planName}`);
            return res.status(HttpStatus.OK).json({ received: true });
          }

          // Get subscription details from Stripe API
          const subscription = await stripe.subscriptions.retrieve(
            session.subscription as string,
          );

          // ONE TRIAL PER WORKSPACE, EVER (migration 074). Check if trial was
          // already granted before giving out another one on plan change.
          const [existing, accountId] = await Promise.all([
            this.prisma.user_subscriptions.findUnique({
              where: { user_id: userId },
              select: { trial_start_at: true, trial_end_at: true },
            }),
            // Migration 095: a profile no longer names a workspace. The
            // subscription is the OWNER's, so the workspace is the one they
            // own — see owned-account.util.ts for why that is right for
            // phase 1 and what replaces it.
            ownedAccountId(this.prisma, userId),
          ]);

          // The row is the workspace OWNER's. metadata.userId must resolve to
          // an owner of a workspace; a user who owns nothing gets no row.
          if (!accountId) {
            this.logger.error(
              `Stripe webhook: user ${userId} owns no workspace; ignoring`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          const onboarding = accountId
            ? await this.prisma.account_onboarding.findUnique({
                where: { account_id: accountId },
                select: { trial_granted_at: true },
              })
            : null;

          const trialAlreadyUsed =
            onboarding?.trial_granted_at != null ||
            existing?.trial_start_at != null;
          const grantTrial = (plan.trial_days ?? 0) > 0 && !trialAlreadyUsed;

          const trialStart = grantTrial ? new Date() : null;
          const trialEnd = grantTrial
            ? new Date(
                Date.now() + (plan.trial_days ?? 0) * 24 * 60 * 60 * 1000,
              )
            : (existing?.trial_end_at ?? null);

          /**
           * ⚠️ NEVER `expired` HERE — same fix as the Razorpay subscription
           * branch above. Stripe has completed a checkout, so the customer is
           * paying; landing `expired` because the workspace had already used
           * its free trial locked out the very people who had just paid.
           */
          const status = grantTrial ? 'trial' : 'active';

          // Update or create user subscription
          await this.prisma.user_subscriptions.upsert({
            where: { user_id: userId },
            create: {
              user_id: userId,
              plan_id: plan.id,
              status,
              billing_cycle: billingCycle as any,
              trial_start_at: trialStart,
              trial_end_at: trialEnd,
              current_period_start: new Date(
                subscription.current_period_start * 1000,
              ),
              current_period_end: new Date(
                subscription.current_period_end * 1000,
              ),
              cancel_at_period_end: subscription.cancel_at_period_end,
              stripe_subscription_id: subscription.id,
              payment_method: 'stripe',
            },
            update: {
              plan_id: plan.id,
              status,
              billing_cycle: billingCycle as any,
              ...(grantTrial
                ? {
                    trial_start_at: trialStart,
                    trial_end_at: trialEnd,
                  }
                : {}),
              current_period_start: new Date(
                subscription.current_period_start * 1000,
              ),
              current_period_end: new Date(
                subscription.current_period_end * 1000,
              ),
              cancel_at_period_end: subscription.cancel_at_period_end,
              stripe_subscription_id: subscription.id,
              payment_method: 'stripe',
            },
          });

          if (
            session.payment_status === 'paid' &&
            session.amount_total != null
          ) {
            await recordBillingPayment(this.prisma, {
              accountId,
              payerUserId: userId,
              gateway: 'stripe',
              paymentId:
                textOf(session.payment_intent) ??
                textOf(session.invoice) ??
                textOf(session.id) ??
                '',
              orderId: textOf(session.id),
              planId: plan.id,
              planName,
              billingCycle,
              amountMinor: Number(session.amount_total),
              currency: textOf(session.currency),
              periodStart: new Date(subscription.current_period_start * 1000),
              periodEnd: new Date(subscription.current_period_end * 1000),
            });
          }

          if (grantTrial && accountId && !onboarding?.trial_granted_at) {
            await this.prisma.account_onboarding.upsert({
              where: { account_id: accountId },
              create: {
                account_id: accountId,
                trial_granted_at: new Date(),
              },
              update: { trial_granted_at: new Date() },
            });
          }

          this.logger.log(
            `Stripe subscription checkout completed for user: ${userId}`,
          );
          break;
        }

        case 'customer.subscription.updated': {
          const subscription = event.data.object;
          const customerId = subscription.customer as string;

          // Retrieve Stripe customer metadata to find userId
          const customer = await stripe.customers.retrieve(customerId);
          const userId = (customer as Stripe.Customer).metadata?.userId;

          if (!userId) {
            this.logger.error(
              'Stripe webhook: User ID not found in customer metadata',
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          const dbStatus = mapStripeSubscriptionStatus(subscription.status);
          if (!dbStatus) {
            this.logger.error(
              `Stripe webhook: unknown subscription status "${subscription.status}" for ${subscription.id}; no change`,
            );
            return res.status(HttpStatus.OK).json({ received: true });
          }

          await this.prisma.user_subscriptions.updateMany({
            where: { stripe_subscription_id: subscription.id },
            data: {
              status: dbStatus,
              current_period_start: new Date(
                subscription.current_period_start * 1000,
              ),
              current_period_end: new Date(
                subscription.current_period_end * 1000,
              ),
              cancel_at_period_end: subscription.cancel_at_period_end,
            },
          });

          this.logger.log(`Stripe subscription updated: ${subscription.id}`);
          break;
        }

        case 'customer.subscription.deleted': {
          const subscription = event.data.object;

          // Same reasoning as the Razorpay cancellation above: no free
          // tier exists to land on, so entitlement ends and the account
          // is sent back through the plan picker.
          await this.prisma.user_subscriptions.updateMany({
            where: { stripe_subscription_id: subscription.id },
            data: {
              status: 'cancelled',
              billing_cycle: null,
              trial_start_at: null,
              trial_end_at: null,
              current_period_end: new Date(),
              cancel_at_period_end: false,
              stripe_subscription_id: null,
              payment_method: 'manual',
            },
          });
          this.logger.log(`Stripe subscription deleted: ${subscription.id}`);
          break;
        }

        case 'invoice.payment_failed': {
          const invoice = event.data.object;

          await this.prisma.user_subscriptions.updateMany({
            where: { stripe_subscription_id: invoice.subscription as string },
            data: { status: 'past_due' },
          });

          this.logger.log(`Stripe invoice payment failed: ${invoice.id}`);
          break;
        }

        default:
          this.logger.log(`Unhandled Stripe event: ${event.type}`);
      }

      return res.status(HttpStatus.OK).json({ received: true });
    } catch (error) {
      this.logger.error('Stripe webhook handler error', error);
      return res
        .status(HttpStatus.INTERNAL_SERVER_ERROR)
        .json({ error: 'Webhook handler failed' });
    }
  }
}
