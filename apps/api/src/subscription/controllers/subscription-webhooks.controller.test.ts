import { createHmac } from 'node:crypto';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  SubscriptionWebhooksController,
  mapRazorpaySubscriptionStatus,
  mapStripeSubscriptionStatus,
} from './subscription-webhooks.controller';
import type { PrismaService } from '../../prisma/prisma.service';
import type { AiCreditsService } from '../../ai/credits/ai-credits.service';
import type { AutopayService } from '../services/autopay.service';

/**
 * ⚠️ A CAPTURED PAYMENT MUST NEVER LAND `expired`.
 *
 * This handler used to run the same status maths as a plan CHANGE: grant a
 * trial if the workspace had not used one, otherwise carry the old window
 * forward and land `expired` if it had lapsed. For a plan change with no
 * money involved that is right. For a payment it was catastrophic, and in
 * exactly the case the /billing screen exists to serve: a lapsed customer
 * paying to get back in was set straight back to `expired` — by their own
 * successful payment. Worse, this webhook lands AFTER the browser's
 * confirm-payment, so it overwrote the `active` that had just let them in.
 * Pay, get in, get thrown out again.
 *
 * The other half: a first-time payer with no trial yet was marked `trial`
 * with a fresh 15-day window, so they were recorded as not-yet-paying and
 * never counted toward MRR.
 */

const WEBHOOK_SECRET = 'test_webhook_secret';

function makePrismaMock() {
  return {
    user_subscriptions: { findUnique: vi.fn(), upsert: vi.fn() },
    subscription_plans: { findUnique: vi.fn() },
    profile: { findUnique: vi.fn() },
    account: { findUnique: vi.fn() },
    account_onboarding: { findUnique: vi.fn(), upsert: vi.fn() },
    ai_credit_orders: { findFirst: vi.fn() },
  };
}

/** Minimal express Response: only status().json() is used. */
function makeRes() {
  const res = {
    statusCode: 0,
    body: undefined as unknown,
    status(code: number) {
      res.statusCode = code;
      return res;
    },
    json(payload: unknown) {
      res.body = payload;
      return res;
    },
  };
  return res;
}

/** A signed raw-body request, the way Razorpay sends one. */
function makeReq(event: unknown, secret = WEBHOOK_SECRET) {
  const rawBody = Buffer.from(JSON.stringify(event), 'utf8');
  const signature = createHmac('sha256', secret)
    .update(rawBody.toString('utf8'))
    .digest('hex');

  return {
    headers: { 'x-razorpay-signature': signature },
    rawBody,
  };
}

function capturedPayment(
  notes: Record<string, string>,
  extra: Record<string, unknown> = {},
  event = 'payment.captured',
) {
  return {
    event,
    payload: {
      payment: {
        entity: {
          id: 'pay_abc123',
          order_id: 'order_TQiCDAwBY8u63y',
          status: 'captured',
          amount: 30000,
          notes,
          ...extra,
        },
      },
    },
  };
}

interface UpsertCall {
  where: Record<string, unknown>;
  create: Record<string, unknown>;
  update: Record<string, unknown>;
}

describe('SubscriptionWebhooksController — Razorpay payment captured', () => {
  let prisma: ReturnType<typeof makePrismaMock>;
  let controller: SubscriptionWebhooksController;

  beforeEach(() => {
    process.env.RAZORPAY_WEBHOOK_SECRET = WEBHOOK_SECRET;

    prisma = makePrismaMock();
    prisma.subscription_plans.findUnique.mockResolvedValue({
      id: 'plan-starter',
      trial_days: 15,
      price_monthly: 300,
      price_yearly: 3000,
    });
    prisma.account.findUnique.mockResolvedValue({ id: 'acc-1' });
    prisma.profile.findUnique.mockResolvedValue({ accountId: 'acc-1' });
    // Not a credit top-up — this order is a plan payment.
    prisma.ai_credit_orders.findFirst.mockResolvedValue(null);

    controller = new SubscriptionWebhooksController(
      prisma as unknown as PrismaService,
      { creditOrder: vi.fn() } as unknown as AiCreditsService,
      { handleWebhook: vi.fn() } as unknown as AutopayService,
    );
  });

  async function deliver(notes: Record<string, string>) {
    const res = makeRes();
    await controller.handleRazorpayWebhook(
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      makeReq(capturedPayment(notes)) as any,
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      res as any,
    );
    return prisma.user_subscriptions.upsert.mock.calls[0]?.[0] as
      | UpsertCall
      | undefined;
  }

  const NOTES = {
    userId: 'owner-1',
    planName: 'STARTER',
    billingCycle: 'monthly',
  };

  /**
   * The regression that matters: this is precisely the customer the locked
   * /billing screen sends to checkout.
   */
  it('lands active for a lapsed workspace paying to come back', async () => {
    prisma.user_subscriptions.findUnique.mockResolvedValue({
      trial_start_at: new Date('2026-08-03T00:00:00Z'),
      trial_end_at: new Date('2026-08-18T00:00:00Z'),
    });
    prisma.account_onboarding.findUnique.mockResolvedValue({
      trial_granted_at: new Date('2026-08-03T00:00:00Z'),
    });

    const call = await deliver(NOTES);

    expect(call?.update.status).toBe('active');
  });

  /** Paying does not buy a trial, whether or not one was ever used. */
  it('lands active for a first payment with no trial history', async () => {
    prisma.user_subscriptions.findUnique.mockResolvedValue(null);
    prisma.account_onboarding.findUnique.mockResolvedValue(null);

    const call = await deliver(NOTES);

    expect(call?.update.status).toBe('active');
    expect(call?.create.status).toBe('active');
  });

  /**
   * The trial columns are the record of the trial this workspace already
   * had. A payment is not a trial grant, so it must not rewrite them — and
   * must not latch `trial_granted_at` either.
   */
  it('leaves the trial columns and the 074 latch untouched', async () => {
    prisma.user_subscriptions.findUnique.mockResolvedValue({
      trial_start_at: new Date('2026-08-03T00:00:00Z'),
      trial_end_at: new Date('2026-08-18T00:00:00Z'),
    });
    prisma.account_onboarding.findUnique.mockResolvedValue({
      trial_granted_at: new Date('2026-08-03T00:00:00Z'),
    });

    const call = await deliver(NOTES);

    expect(call?.update).not.toHaveProperty('trial_start_at');
    expect(call?.update).not.toHaveProperty('trial_end_at');
    expect(prisma.account_onboarding.upsert).not.toHaveBeenCalled();
  });

  /** The paid period starts when the money arrives, not when a trial ends. */
  it('starts the billing period at the payment, not at a trial end', async () => {
    prisma.user_subscriptions.findUnique.mockResolvedValue({
      trial_start_at: new Date('2026-08-03T00:00:00Z'),
      trial_end_at: new Date('2027-01-01T00:00:00Z'),
    });
    prisma.account_onboarding.findUnique.mockResolvedValue({
      trial_granted_at: new Date('2026-08-03T00:00:00Z'),
    });

    const call = await deliver(NOTES);
    const start = call?.update.current_period_start as Date;

    expect(Math.abs(start.getTime() - Date.now())).toBeLessThan(60_000);
  });

  it('writes the subscription for the user named in the order notes', async () => {
    prisma.user_subscriptions.findUnique.mockResolvedValue(null);
    prisma.account_onboarding.findUnique.mockResolvedValue(null);

    const call = await deliver(NOTES);

    expect(call?.where).toEqual({ user_id: 'owner-1' });
  });

  /** The signature is the only thing authenticating a webhook. */
  it('refuses a body whose signature does not match', async () => {
    const res = makeRes();
    await controller.handleRazorpayWebhook(
      {
        headers: { 'x-razorpay-signature': 'deadbeef' },
        rawBody: Buffer.from(JSON.stringify(capturedPayment(NOTES)), 'utf8'),
        // eslint-disable-next-line @typescript-eslint/no-explicit-any
      } as any,
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      res as any,
    );

    expect(res.statusCode).toBe(400);
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });
});

describe('SubscriptionWebhooksController — hardening (C-1, H-14)', () => {
  let prisma: ReturnType<typeof makePrismaMock>;
  let controller: SubscriptionWebhooksController;
  let autopay: { handleWebhook: ReturnType<typeof vi.fn> };

  const NOTES = {
    userId: 'owner-1',
    planName: 'STARTER',
    billingCycle: 'monthly',
  };

  beforeEach(() => {
    process.env.RAZORPAY_WEBHOOK_SECRET = WEBHOOK_SECRET;
    process.env.STRIPE_SECRET_KEY = 'sk_test_x';
    process.env.STRIPE_WEBHOOK_SECRET = 'whsec_test';
    prisma = makePrismaMock();
    prisma.subscription_plans.findUnique.mockResolvedValue({
      id: 'plan-starter',
      trial_days: 15,
      price_monthly: 300,
      price_yearly: 3000,
    });
    prisma.account.findUnique.mockResolvedValue({ id: 'acc-1' });
    prisma.user_subscriptions.findUnique.mockResolvedValue(null);
    autopay = { handleWebhook: vi.fn() };
    controller = new SubscriptionWebhooksController(
      prisma as unknown as PrismaService,
      { creditByGatewayOrderId: vi.fn() } as unknown as AiCreditsService,
      autopay as unknown as AutopayService,
    );
  });

  async function rzp(event: unknown, secret?: string) {
    const res = makeRes();
    // eslint-disable-next-line @typescript-eslint/no-explicit-any
    await controller.handleRazorpayWebhook(makeReq(event, secret) as any, res as any);
    return res;
  }

  it('Razorpay: fails closed with 503 when the webhook secret is unset', async () => {
    delete process.env.RAZORPAY_WEBHOOK_SECRET;
    // Signed with the empty key, which the old code would have accepted.
    const res = await rzp(capturedPayment(NOTES), '');
    expect(res.statusCode).toBe(503);
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('Stripe: fails closed with 503 when the webhook secret is unset', async () => {
    delete process.env.STRIPE_WEBHOOK_SECRET;
    const res = makeRes();
    await controller.handleStripeWebhook(
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      { headers: { 'stripe-signature': 't=1,v1=abc' }, rawBody: Buffer.from('{}') } as any,
      // eslint-disable-next-line @typescript-eslint/no-explicit-any
      res as any,
    );
    expect(res.statusCode).toBe(503);
  });

  it('ignores payment.authorized (not money)', async () => {
    const res = await rzp(
      capturedPayment(NOTES, { status: 'authorized' }, 'payment.authorized'),
    );
    expect(res.statusCode).toBe(200);
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('ignores a payment.captured event whose entity is not captured', async () => {
    await rzp(capturedPayment(NOTES, { status: 'authorized' }));
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('ignores a payment whose amount is not the plan price', async () => {
    await rzp(capturedPayment(NOTES, { amount: 100 }));
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('ignores a user who owns no workspace', async () => {
    prisma.account.findUnique.mockResolvedValue(null);
    await rzp(capturedPayment(NOTES));
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('is idempotent: the same order already applied is a no-op', async () => {
    prisma.user_subscriptions.findUnique.mockResolvedValue({
      razorpay_subscription_id: 'order_TQiCDAwBY8u63y',
      status: 'active',
    });
    await rzp(capturedPayment(NOTES));
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('processes a genuine captured payment', async () => {
    await rzp(capturedPayment(NOTES));
    expect(prisma.user_subscriptions.upsert).toHaveBeenCalledTimes(1);
  });

  /**
   * A mandate renewal raises payment.captured as well as
   * subscription.charged. Only the latter knows the period Razorpay billed,
   * so the payment handler must stand aside or it writes a second period
   * computed from "now".
   */
  it('leaves an autopay renewal payment to subscription.charged', async () => {
    await rzp(capturedPayment({ ...NOTES, kind: 'plan_autopay' }));
    await rzp(capturedPayment(NOTES, { invoice_id: 'inv_1' }));
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('routes every mandate event to the autopay service', async () => {
    const payload = { subscription: { entity: { id: 'sub_1' } } };
    for (const name of [
      'subscription.authenticated',
      'subscription.charged',
      'subscription.halted',
      'subscription.cancelled',
    ]) {
      await rzp({ event: name, payload });
    }
    expect(autopay.handleWebhook).toHaveBeenCalledTimes(4);
    expect(autopay.handleWebhook).toHaveBeenCalledWith('subscription.charged', payload);
    expect(prisma.user_subscriptions.upsert).not.toHaveBeenCalled();
  });

  it('maps gateway statuses: only known-good states are active', async () => {
    const r = mapRazorpaySubscriptionStatus;
    const s = mapStripeSubscriptionStatus;
    for (const x of ['halted', 'paused', 'pending']) expect(r(x)).toBe('past_due');
    expect(r('active')).toBe('active');
    expect(r('something_new')).toBeNull();
    for (const x of ['unpaid', 'paused', 'past_due']) expect(s(x)).toBe('past_due');
    expect(s('incomplete_expired')).toBe('expired');
    expect(s('active')).toBe('active');
    expect(s('something_new')).toBeNull();
  });
});
