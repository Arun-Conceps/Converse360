import { recordBillingPayment } from '../billing-payments.util';
import { ownedAccountId } from '../owned-account.util';
import { createHmac, timingSafeEqual } from 'node:crypto';
import { HttpException, HttpStatus, Injectable, Logger } from '@nestjs/common';
import Razorpay from 'razorpay';
import { PrismaService } from '../../prisma/prisma.service';
import {
  type BillingCycle,
  expectedAmountPaise,
  isBillingCycle,
} from '../razorpay-payment.util';

/**
 * ============================================================
 * Plan autopay: Razorpay recurring subscriptions (migration 111).
 *
 * TWO WAYS TO PAY, ONE SWITCH
 *
 *   manual  (autopay_status NULL) — one Razorpay order per period, as
 *           before. The subscription sweep lapses the row once the period
 *           it bought has ended.
 *   autopay — the owner authorises a card / UPI mandate once and Razorpay
 *           charges every cycle. Each `subscription.charged` webhook moves
 *           the period forward.
 *
 * RULES THAT KEEP THE TWO FROM FIGHTING
 *
 *   - Switching ON never double-charges. If the workspace is already paid
 *     (or trialling) until a date, the mandate STARTS on that date; the
 *     owner only authorises now. Only a workspace with nothing running is
 *     charged at checkout.
 *   - Switching OFF never takes away what was paid for. The mandate is
 *     cancelled at Razorpay so nothing more is charged, the current period
 *     stays exactly as it is, and when it ends the owner pays manually —
 *     the sweep treats the row like any other manual one.
 *   - Money arrived ⇒ `active`, period taken from Razorpay's own
 *     current_start/current_end (never computed from "now"), trial columns
 *     untouched. Same rule as confirm-payment and the payment webhook.
 *   - While autopay is ON, manual checkout is refused (razorpay.controller)
 *     so a customer cannot pay twice for one period.
 *
 * ⚠️ Prisma bypasses RLS. Every entry point resolves the subscription row
 * from `accounts.owner_user_id` of the caller's workspace, and every
 * webhook resolves it from the mandate id WE stored — never from an id or
 * user in a request body.
 * ============================================================
 */

/** Plans a mandate can be set up for. Enterprise is quoted and invoiced. */
export const AUTOPAY_PLANS = ['STARTER', 'GROWTH'] as const;

/** How many cycles a mandate covers before it must be renewed. */
const TOTAL_COUNT: Record<BillingCycle, number> = { monthly: 120, yearly: 10 };

/**
 * A mandate cannot start in the past, and one starting in a few seconds
 * races the checkout. Anything closer than this is charged immediately.
 */
const MIN_START_LEAD_MS = 10 * 60_000;

export type AutopayStatus = 'off' | 'pending' | 'active' | 'halted';

export interface AutopayState {
  /** The switch: true only once Razorpay holds an authorised mandate. */
  enabled: boolean;
  status: AutopayStatus;
  /** False when this workspace cannot use autopay; see `unavailableReason`. */
  available: boolean;
  unavailableReason: string | null;
  planName: string | null;
  planDisplayName: string | null;
  billingCycle: BillingCycle | null;
  /** What each cycle charges, in paise. */
  amountPaise: number | null;
  /** When Razorpay will next charge (autopay on), ISO. */
  nextChargeAt: string | null;
  /** When the period already paid for ends, ISO. */
  periodEndsAt: string | null;
}

export interface AutopaySetup {
  subscriptionId: string;
  /** Publishable key for Razorpay Checkout on the web. */
  keyId: string;
  /** Razorpay-hosted authorisation page, used by the mobile app. */
  shortUrl: string | null;
  planName: string;
  billingCycle: BillingCycle;
  amountPaise: number;
  /** null = charged at checkout; otherwise the first charge date, ISO. */
  firstChargeAt: string | null;
}

/** Razorpay entity shapes we read; the SDK's types are looser than useful. */
interface RzpSubscription {
  id: string;
  plan_id: string;
  status: string;
  current_start?: number | null;
  current_end?: number | null;
  paid_count?: number;
  short_url?: string;
  notes?: Record<string, unknown> | unknown[];
}
/** The parts of a Razorpay webhook payload the mandate events carry. */
interface WebhookPayload {
  subscription?: { entity?: RzpSubscription };
  payment?: { entity?: RzpPayment };
  invoice?: { entity?: { subscription_id?: unknown } };
}
interface RzpPayment {
  id: string;
  order_id?: string | null;
  status: string;
  amount: number | string;
  currency?: string;
}

function reject(
  error: string,
  code: string,
  status: HttpStatus = HttpStatus.BAD_REQUEST,
): HttpException {
  return new HttpException({ error, code }, status);
}

/** Razorpay's SDK rejects with a plain object, not an Error. */
function gatewayText(err: unknown): string {
  if (err instanceof Error) return err.message;
  const e = err as { error?: { description?: string }; statusCode?: number };
  return e?.error?.description ?? `status ${e?.statusCode ?? 'unknown'}`;
}

function notesOf(sub: RzpSubscription): Record<string, unknown> {
  return sub.notes && !Array.isArray(sub.notes) ? sub.notes : {};
}

/** Razorpay signs `<payment_id>|<subscription_id>` for subscription checkout. */
export function verifySubscriptionSignature(
  paymentId: string,
  subscriptionId: string,
  signature: string,
  keySecret: string,
): boolean {
  const expected = createHmac('sha256', keySecret)
    .update(`${paymentId}|${subscriptionId}`)
    .digest('hex');
  const given = Buffer.from(signature, 'utf8');
  const want = Buffer.from(expected, 'utf8');
  return given.length === want.length && timingSafeEqual(given, want);
}

/**
 * When the mandate's first charge should fall: at the end of whatever the
 * workspace already has, or now if it has nothing running.
 */
export function firstChargeAt(
  row: {
    status: string;
    current_period_end: Date | null;
    trial_end_at: Date | null;
  },
  now = Date.now(),
): Date | null {
  const end =
    row.status === 'active' || row.status === 'past_due'
      ? row.current_period_end
      : row.status === 'trial'
        ? row.trial_end_at
        : null;
  if (!end || end.getTime() - now < MIN_START_LEAD_MS) return null;
  return end;
}

@Injectable()
export class AutopayService {
  private readonly logger = new Logger(AutopayService.name);

  constructor(private readonly prisma: PrismaService) {}

  // ------------------------------------------------------------
  // Gateway
  // ------------------------------------------------------------

  private isConfigured(): boolean {
    return !!(process.env.RAZORPAY_KEY_ID && process.env.RAZORPAY_KEY_SECRET);
  }

  private gateway() {
    const keyId = process.env.RAZORPAY_KEY_ID;
    const keySecret = process.env.RAZORPAY_KEY_SECRET;
    if (!keyId || !keySecret) {
      throw reject(
        'Payments are not configured on the server.',
        'not_configured',
        HttpStatus.SERVICE_UNAVAILABLE,
      );
    }
    return {
      rzp: new Razorpay({ key_id: keyId, key_secret: keySecret }),
      keyId,
      keySecret,
    };
  }

  // ------------------------------------------------------------
  // The subscription row
  // ------------------------------------------------------------

  private async ownerUserId(accountId: string): Promise<string> {
    const account = await this.prisma.account.findUnique({
      where: { id: accountId },
      select: { ownerUserId: true },
    });
    if (!account) throw reject('Account not found', 'not_found', 404);
    return account.ownerUserId;
  }

  private loadRow(userId: string) {
    return this.prisma.user_subscriptions.findUnique({
      where: { user_id: userId },
      select: {
        user_id: true,
        status: true,
        billing_cycle: true,
        trial_end_at: true,
        current_period_end: true,
        razorpay_autopay_id: true,
        autopay_status: true,
        subscription_plans: {
          select: {
            id: true,
            name: true,
            display_name: true,
            price_monthly: true,
            price_yearly: true,
          },
        },
      },
    });
  }

  private toState(
    row: Awaited<ReturnType<AutopayService['loadRow']>>,
  ): AutopayState {
    const status = (row?.autopay_status ?? 'off') as AutopayStatus;
    const plan = row?.subscription_plans ?? null;
    const cycle: BillingCycle | null = isBillingCycle(row?.billing_cycle)
      ? row.billing_cycle
      : plan
        ? 'monthly'
        : null;
    const amount = plan && cycle ? expectedAmountPaise(plan, cycle) : null;

    let unavailableReason: string | null = null;
    if (!this.isConfigured()) {
      unavailableReason = 'Online payments are not configured.';
    } else if (!row || !plan) {
      unavailableReason = 'Choose a plan first.';
    } else if (!(AUTOPAY_PLANS as readonly string[]).includes(plan.name)) {
      unavailableReason =
        'This plan is invoiced. Contact sales to change how you pay.';
    } else if (!amount || amount <= 0) {
      unavailableReason = 'This plan has no price for its billing cycle.';
    }

    const nextCharge =
      status === 'active' && row
        ? row.status === 'trial'
          ? row.trial_end_at
          : row.current_period_end
        : null;

    return {
      enabled: status === 'active',
      status,
      // An existing mandate can always be switched OFF, even if it could
      // not be set up again today.
      available: unavailableReason === null || status !== 'off',
      unavailableReason,
      planName: plan?.name ?? null,
      planDisplayName: plan?.display_name ?? null,
      billingCycle: cycle,
      amountPaise: amount,
      nextChargeAt: nextCharge ? nextCharge.toISOString() : null,
      periodEndsAt: row?.current_period_end
        ? row.current_period_end.toISOString()
        : null,
    };
  }

  async getState(accountId: string): Promise<AutopayState> {
    const userId = await this.ownerUserId(accountId);
    return this.toState(await this.loadRow(userId));
  }

  /** Used by manual checkout to refuse paying twice for one period. */
  async isAutopayActiveForUser(userId: string): Promise<boolean> {
    const row = await this.prisma.user_subscriptions.findUnique({
      where: { user_id: userId },
      select: { autopay_status: true },
    });
    return row?.autopay_status === 'active';
  }

  // ------------------------------------------------------------
  // Razorpay plans
  // ------------------------------------------------------------

  /**
   * The Razorpay Plan that charges `amount` for this plan and cycle,
   * created on first use. Keyed by amount: see razorpay_plan_map.
   */
  private async ensureRazorpayPlan(
    rzp: Razorpay,
    plan: { id: string; name: string; display_name: string },
    cycle: BillingCycle,
    amount: number,
  ): Promise<string> {
    const key = {
      plan_id: plan.id,
      billing_cycle: cycle,
      amount_paise: BigInt(amount),
    };
    const existing = await this.prisma.razorpay_plan_map.findUnique({
      where: { plan_id_billing_cycle_amount_paise: key },
      select: { razorpay_plan_id: true },
    });
    if (existing) return existing.razorpay_plan_id;

    let created: { id: string };
    try {
      created = await rzp.plans.create({
        period: cycle,
        interval: 1,
        item: {
          name: `Converse360 ${plan.display_name} (${cycle})`,
          amount,
          currency: 'INR',
        },
        notes: { planName: plan.name, billingCycle: cycle },
      });
    } catch (err) {
      this.logger.error(`[autopay] plan create failed: ${gatewayText(err)}`);
      throw reject(
        'Could not set up autopay with the payment gateway.',
        'gateway_unavailable',
        HttpStatus.BAD_GATEWAY,
      );
    }

    try {
      await this.prisma.razorpay_plan_map.create({
        data: { ...key, razorpay_plan_id: created.id },
      });
      return created.id;
    } catch {
      // Lost a race with a concurrent enable: use the winner's plan. The
      // Razorpay plan we just made is unused and harmless.
      const winner = await this.prisma.razorpay_plan_map.findUnique({
        where: { plan_id_billing_cycle_amount_paise: key },
        select: { razorpay_plan_id: true },
      });
      if (!winner)
        throw reject('Could not set up autopay.', 'plan_map_failed', 500);
      return winner.razorpay_plan_id;
    }
  }

  // ------------------------------------------------------------
  // Switch ON
  // ------------------------------------------------------------

  /**
   * Create the mandate. It is `pending` until the owner authorises it —
   * in Razorpay Checkout on the web (then `verify`), or on the hosted
   * `shortUrl` from the mobile app (then the webhook).
   */
  async enable(
    accountId: string,
    requestedCycle?: unknown,
  ): Promise<AutopaySetup> {
    if (requestedCycle !== undefined && !isBillingCycle(requestedCycle)) {
      throw reject('Invalid billing cycle', 'bad_cycle');
    }
    const userId = await this.ownerUserId(accountId);
    const row = await this.loadRow(userId);
    const state = this.toState(row);
    if (!row || state.unavailableReason) {
      throw reject(
        state.unavailableReason ?? 'Choose a plan first.',
        'unavailable',
        409,
      );
    }
    if (row.autopay_status === 'active') {
      throw reject('Autopay is already on.', 'already_on', 409);
    }

    const plan = row.subscription_plans;
    const cycle: BillingCycle = isBillingCycle(requestedCycle)
      ? requestedCycle
      : (state.billingCycle ?? 'monthly');
    const amount = expectedAmountPaise(plan, cycle);
    if (amount <= 0) {
      throw reject(
        'This plan has no price for that billing cycle.',
        'no_price',
      );
    }

    const { rzp, keyId } = this.gateway();
    const razorpayPlanId = await this.ensureRazorpayPlan(
      rzp,
      plan,
      cycle,
      amount,
    );

    // A previous attempt that was never authorised (or that Razorpay
    // halted) must not stay live beside the new one: if the owner later
    // opened its link it would start charging on a mandate we no longer
    // track.
    if (row.razorpay_autopay_id) {
      await this.cancelAtGateway(rzp, row.razorpay_autopay_id);
    }

    const startAt = firstChargeAt(row);
    let sub: RzpSubscription;
    try {
      sub = (await rzp.subscriptions.create({
        plan_id: razorpayPlanId,
        total_count: TOTAL_COUNT[cycle],
        customer_notify: 1,
        ...(startAt ? { start_at: Math.floor(startAt.getTime() / 1000) } : {}),
        notes: {
          kind: 'plan_autopay',
          userId,
          accountId,
          planName: plan.name,
          billingCycle: cycle,
        },
      })) as unknown as RzpSubscription;
    } catch (err) {
      this.logger.error(
        `[autopay] subscription create failed: ${gatewayText(err)}`,
      );
      throw reject(
        'Could not set up autopay with the payment gateway.',
        'gateway_unavailable',
        HttpStatus.BAD_GATEWAY,
      );
    }

    await this.prisma.user_subscriptions.update({
      where: { user_id: userId },
      data: { razorpay_autopay_id: sub.id, autopay_status: 'pending' },
    });

    return {
      subscriptionId: sub.id,
      keyId,
      shortUrl: sub.short_url ?? null,
      planName: plan.name,
      billingCycle: cycle,
      amountPaise: amount,
      firstChargeAt: startAt ? startAt.toISOString() : null,
    };
  }

  /**
   * Razorpay Checkout's success callback for a mandate.
   *
   * The signature proves Razorpay authorised THIS payment for THIS
   * subscription; the subscription must also be the one we stored for
   * the caller's workspace, so a valid triple from another workspace
   * cannot switch this one on.
   */
  async verify(
    accountId: string,
    body: {
      subscriptionId?: unknown;
      paymentId?: unknown;
      signature?: unknown;
    },
  ): Promise<AutopayState> {
    const subscriptionId =
      typeof body.subscriptionId === 'string' ? body.subscriptionId.trim() : '';
    const paymentId =
      typeof body.paymentId === 'string' ? body.paymentId.trim() : '';
    const signature =
      typeof body.signature === 'string' ? body.signature.trim() : '';
    if (!subscriptionId || !paymentId || !signature) {
      throw reject('Missing required fields', 'bad_request');
    }

    const { rzp, keySecret } = this.gateway();
    if (
      !verifySubscriptionSignature(
        paymentId,
        subscriptionId,
        signature,
        keySecret,
      )
    ) {
      throw reject('Payment could not be verified.', 'bad_signature');
    }

    const userId = await this.ownerUserId(accountId);
    const row = await this.loadRow(userId);
    if (!row || row.razorpay_autopay_id !== subscriptionId) {
      throw reject(
        'This autopay setup is no longer current.',
        'mandate_mismatch',
        409,
      );
    }

    let sub: RzpSubscription;
    try {
      sub = (await rzp.subscriptions.fetch(
        subscriptionId,
      )) as unknown as RzpSubscription;
    } catch (err) {
      this.logger.error(
        `[autopay] subscription fetch failed: ${gatewayText(err)}`,
      );
      throw reject(
        'Could not verify autopay with the payment gateway.',
        'gateway_unavailable',
        HttpStatus.BAD_GATEWAY,
      );
    }
    if (notesOf(sub).userId !== userId) {
      throw reject(
        'This autopay setup does not belong to this workspace.',
        'mandate_mismatch',
        409,
      );
    }
    if (sub.status !== 'authenticated' && sub.status !== 'active') {
      throw reject(
        'Autopay has not been authorised yet.',
        'not_authorised',
        409,
      );
    }

    // Charged at checkout (nothing was running): the first period starts
    // now, exactly as the `subscription.charged` webhook would record it.
    if (sub.status === 'active' && (sub.paid_count ?? 0) > 0) {
      try {
        const payment = (await rzp.payments.fetch(
          paymentId,
        )) as unknown as RzpPayment;
        await this.applyCharge(userId, sub, payment);
      } catch (err) {
        // The webhook will apply it; the mandate itself is still good.
        this.logger.warn(
          `[autopay] could not apply first charge on verify: ${gatewayText(err)}`,
        );
      }
    }

    await this.prisma.user_subscriptions.updateMany({
      where: { user_id: userId, razorpay_autopay_id: subscriptionId },
      data: { autopay_status: 'active' },
    });

    return this.toState(await this.loadRow(userId));
  }

  // ------------------------------------------------------------
  // Switch OFF
  // ------------------------------------------------------------

  /**
   * Cancel the mandate. The period already paid for is untouched; when it
   * ends the owner pays manually.
   *
   * Cancelled at Razorpay FIRST: reporting "off" while Razorpay still holds
   * a live mandate would charge someone who switched autopay off.
   */
  async disable(accountId: string): Promise<AutopayState> {
    const userId = await this.ownerUserId(accountId);
    const row = await this.loadRow(userId);
    if (!row?.razorpay_autopay_id) return this.toState(row);

    const { rzp } = this.gateway();
    const stopped = await this.cancelAtGateway(rzp, row.razorpay_autopay_id);
    if (!stopped) {
      throw reject(
        'Could not turn autopay off with the payment gateway. Please try again.',
        'gateway_unavailable',
        HttpStatus.BAD_GATEWAY,
      );
    }

    await this.prisma.user_subscriptions.updateMany({
      where: { user_id: userId, razorpay_autopay_id: row.razorpay_autopay_id },
      data: { razorpay_autopay_id: null, autopay_status: null },
    });
    return this.toState(await this.loadRow(userId));
  }

  /**
   * True once Razorpay can no longer charge on this mandate — cancelled
   * now, or already in a state that cannot charge.
   */
  private async cancelAtGateway(
    rzp: Razorpay,
    subscriptionId: string,
  ): Promise<boolean> {
    try {
      await rzp.subscriptions.cancel(subscriptionId, false);
      return true;
    } catch (err) {
      try {
        const sub = (await rzp.subscriptions.fetch(
          subscriptionId,
        )) as unknown as RzpSubscription;
        if (['cancelled', 'completed', 'expired'].includes(sub.status))
          return true;
      } catch {
        /* fall through */
      }
      this.logger.error(
        `[autopay] cancel ${subscriptionId} failed: ${gatewayText(err)}`,
      );
      return false;
    }
  }

  // ------------------------------------------------------------
  // Webhooks
  // ------------------------------------------------------------

  /**
   * A paid cycle. The ONLY place a mandate moves a period forward
   * (verify reuses it). Verifies the charge against the Razorpay plan it
   * was authorised on, not today's price.
   */
  private async applyCharge(
    userId: string,
    sub: RzpSubscription,
    payment: RzpPayment | undefined,
  ): Promise<boolean> {
    if (!payment || payment.status !== 'captured') {
      this.logger.warn(
        `[autopay] ${sub.id}: charge without a captured payment; ignoring`,
      );
      return false;
    }
    const map = await this.prisma.razorpay_plan_map.findUnique({
      where: { razorpay_plan_id: sub.plan_id },
      select: { plan_id: true, billing_cycle: true, amount_paise: true },
    });
    if (!map) {
      this.logger.error(
        `[autopay] ${sub.id}: unknown Razorpay plan ${sub.plan_id}; ignoring`,
      );
      return false;
    }
    if (Number(payment.amount) !== Number(map.amount_paise)) {
      this.logger.error(
        `[autopay] ${sub.id}: charged ${payment.amount}, plan is ${map.amount_paise}; ignoring`,
      );
      return false;
    }
    if (
      !sub.current_start ||
      !sub.current_end ||
      !isBillingCycle(map.billing_cycle)
    ) {
      this.logger.error(
        `[autopay] ${sub.id}: charge without a billing period; ignoring`,
      );
      return false;
    }

    const result = await this.prisma.user_subscriptions.updateMany({
      where: { user_id: userId, razorpay_autopay_id: sub.id },
      data: {
        plan_id: map.plan_id,
        status: 'active',
        billing_cycle: map.billing_cycle,
        current_period_start: new Date(sub.current_start * 1000),
        current_period_end: new Date(sub.current_end * 1000),
        cancel_at_period_end: false,
        // What paid for THIS period, like a manual payment records it —
        // so if autopay is later switched off the sweep lapses the row
        // at period end exactly as it would a manual one.
        razorpay_subscription_id: payment.order_id || payment.id,
        payment_method: 'razorpay',
        autopay_status: 'active',
      },
    });
    if (result.count > 0) {
      // A receipt only (migration 118). The period above is already
      // written; nothing here may fail the webhook that paid for it.
      try {
        const [owned, plan] = await Promise.all([
          ownedAccountId(this.prisma, userId),
          this.prisma.subscription_plans.findUnique({
            where: { id: map.plan_id },
            select: { name: true },
          }),
        ]);
        if (owned) {
          await recordBillingPayment(this.prisma, {
            accountId: owned,
            payerUserId: userId,
            gateway: 'razorpay',
            paymentId: payment.id,
            orderId: payment.order_id ?? null,
            kind: 'renewal',
            planId: map.plan_id,
            planName: plan?.name ?? null,
            billingCycle: map.billing_cycle,
            amountMinor: payment.amount,
            currency: payment.currency,
            periodStart: new Date(sub.current_start * 1000),
            periodEnd: new Date(sub.current_end * 1000),
          });
        }
      } catch (err) {
        this.logger.warn(
          `[autopay] ${sub.id}: renewal applied, receipt not recorded: ${gatewayText(err)}`,
        );
      }
    }
    return result.count > 0;
  }

  /**
   * Every `subscription.*` event, plus `invoice.payment_failed`. Never
   * throws for a malformed or foreign event: Razorpay retries non-2xx
   * deliveries, and a payload we will never understand must not be
   * redelivered for days.
   */
  async handleWebhook(eventName: string, raw: unknown): Promise<void> {
    const payload = (raw ?? {}) as WebhookPayload;
    if (eventName === 'invoice.payment_failed') {
      const subId = payload.invoice?.entity?.subscription_id;
      if (typeof subId === 'string' && subId) {
        await this.prisma.user_subscriptions.updateMany({
          where: { razorpay_autopay_id: subId, status: 'active' },
          data: { status: 'past_due' },
        });
      }
      return;
    }

    const sub = payload.subscription?.entity;
    if (!sub?.id) {
      this.logger.warn(`[autopay] ${eventName} without a subscription entity`);
      return;
    }

    const row = await this.prisma.user_subscriptions.findFirst({
      where: { razorpay_autopay_id: sub.id },
      select: { user_id: true, current_period_end: true },
    });

    if (!row) {
      // A mandate we no longer track (replaced or switched off) that the
      // customer has now authorised or been charged on. Stop it charging.
      if (
        [
          'subscription.authenticated',
          'subscription.activated',
          'subscription.charged',
        ].includes(eventName)
      ) {
        this.logger.error(
          `[autopay] ${eventName} for untracked mandate ${sub.id} (notes.userId=${String(notesOf(sub).userId)}); cancelling it` +
            (eventName === 'subscription.charged'
              ? ' — a charge was taken and may need a manual refund'
              : ''),
        );
        if (this.isConfigured())
          await this.cancelAtGateway(this.gateway().rzp, sub.id);
      }
      return;
    }

    switch (eventName) {
      case 'subscription.authenticated':
      case 'subscription.activated':
      case 'subscription.resumed':
        // Authorised. Entitlement moves only on `charged`.
        await this.prisma.user_subscriptions.updateMany({
          where: { razorpay_autopay_id: sub.id },
          data: { autopay_status: 'active' },
        });
        return;

      case 'subscription.charged':
        await this.applyCharge(row.user_id, sub, payload.payment?.entity);
        return;

      case 'subscription.pending':
        // A renewal failed and Razorpay is retrying: dunning, which is
        // `past_due` (still entitled — see get_account_entitlement).
        await this.prisma.user_subscriptions.updateMany({
          where: { razorpay_autopay_id: sub.id, status: 'active' },
          data: { status: 'past_due' },
        });
        return;

      case 'subscription.halted':
      case 'subscription.paused': {
        // Razorpay has stopped charging. The owner must pay manually or
        // switch autopay on again; the period they had is over.
        const ended =
          !row.current_period_end ||
          row.current_period_end.getTime() < Date.now();
        await this.prisma.user_subscriptions.updateMany({
          where: { razorpay_autopay_id: sub.id },
          data: {
            autopay_status: 'halted',
            ...(ended ? { status: 'expired' } : {}),
          },
        });
        return;
      }

      case 'subscription.cancelled':
      case 'subscription.completed':
      case 'subscription.expired':
        // The mandate is gone; the period already paid for is not. Back to
        // manual pay — the sweep lapses the row when that period ends.
        await this.prisma.user_subscriptions.updateMany({
          where: { razorpay_autopay_id: sub.id },
          data: { razorpay_autopay_id: null, autopay_status: null },
        });
        return;

      default:
        this.logger.log(`[autopay] unhandled ${eventName} for ${sub.id}`);
    }
  }
}
