import { createHmac } from 'node:crypto';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { HttpException } from '@nestjs/common';
import type { PrismaService } from '../../prisma/prisma.service';

const rzpMock = vi.hoisted(() => ({
  plansCreate: vi.fn(),
  subsCreate: vi.fn(),
  subsFetch: vi.fn(),
  subsCancel: vi.fn(),
  paymentsFetch: vi.fn(),
}));
vi.mock('razorpay', () => ({
  default: class {
    plans = { create: rzpMock.plansCreate };
    subscriptions = {
      create: rzpMock.subsCreate,
      fetch: rzpMock.subsFetch,
      cancel: rzpMock.subsCancel,
    };
    payments = { fetch: rzpMock.paymentsFetch };
  },
}));

import {
  AutopayService,
  firstChargeAt,
  verifySubscriptionSignature,
} from './autopay.service';

/**
 * What is pinned here, and why each one matters:
 *
 *   - Switching ON never double-charges: a workspace already paid (or
 *     trialling) until a date gets a mandate that STARTS on that date.
 *   - Switching OFF is cancelled at Razorpay first, and never reported as
 *     off while Razorpay could still charge.
 *   - A renewal moves the period to what Razorpay billed, is checked
 *     against the price the mandate was authorised at, and never touches
 *     the trial columns.
 *   - A mandate we no longer track is cancelled, not honoured.
 *   - Checkout verification is bound to THIS workspace's mandate.
 */

const KEY_SECRET = 'test_secret';
const DAY = 86_400_000;

const STARTER = {
  id: 'plan-starter',
  name: 'STARTER',
  display_name: 'Starter',
  price_monthly: 300,
  price_yearly: 3000,
};

function row(over: Record<string, unknown> = {}) {
  return {
    user_id: 'owner-1',
    status: 'active',
    billing_cycle: 'monthly',
    trial_end_at: null,
    current_period_end: new Date(Date.now() + 10 * DAY),
    razorpay_autopay_id: null,
    autopay_status: null,
    subscription_plans: STARTER,
    ...over,
  };
}

function makePrisma() {
  return {
    account: {
      findUnique: vi
        .fn()
        .mockResolvedValue({ id: 'acc-1', ownerUserId: 'owner-1' }),
    },
    subscription_plans: {
      findUnique: vi.fn().mockResolvedValue({ name: 'STARTER' }),
    },
    billing_payments: {
      createMany: vi.fn().mockResolvedValue({ count: 1 }),
    },
    user_subscriptions: {
      findUnique: vi.fn().mockResolvedValue(row()),
      findFirst: vi.fn().mockResolvedValue(null),
      update: vi.fn(),
      updateMany: vi.fn().mockResolvedValue({ count: 1 }),
    },
    razorpay_plan_map: {
      findUnique: vi.fn().mockResolvedValue({
        razorpay_plan_id: 'plan_rzp_1',
        plan_id: 'plan-starter',
        billing_cycle: 'monthly',
        amount_paise: 30000n,
      }),
      create: vi.fn(),
    },
  };
}

describe('AutopayService', () => {
  let prisma: ReturnType<typeof makePrisma>;
  let service: AutopayService;

  beforeEach(() => {
    process.env.RAZORPAY_KEY_ID = 'rzp_test_key';
    process.env.RAZORPAY_KEY_SECRET = KEY_SECRET;
    for (const fn of Object.values(rzpMock)) fn.mockReset();
    prisma = makePrisma();
    service = new AutopayService(prisma as unknown as PrismaService);
  });

  afterEach(() => {
    delete process.env.RAZORPAY_KEY_ID;
    delete process.env.RAZORPAY_KEY_SECRET;
  });

  describe('firstChargeAt', () => {
    const now = Date.UTC(2026, 11, 5);

    it('starts at the end of a period already paid for', () => {
      const end = new Date(now + 10 * DAY);
      expect(
        firstChargeAt(
          { status: 'active', current_period_end: end, trial_end_at: null },
          now,
        ),
      ).toEqual(end);
    });

    it('starts at trial end for a trialling workspace', () => {
      const end = new Date(now + 3 * DAY);
      expect(
        firstChargeAt(
          { status: 'trial', current_period_end: null, trial_end_at: end },
          now,
        ),
      ).toEqual(end);
    });

    it('charges now when nothing is running', () => {
      expect(
        firstChargeAt(
          {
            status: 'expired',
            current_period_end: new Date(now - DAY),
            trial_end_at: null,
          },
          now,
        ),
      ).toBeNull();
      // Ending in a minute: too close to schedule, charge now instead.
      expect(
        firstChargeAt(
          {
            status: 'active',
            current_period_end: new Date(now + 60_000),
            trial_end_at: null,
          },
          now,
        ),
      ).toBeNull();
    });
  });

  describe('enable', () => {
    beforeEach(() => {
      rzpMock.subsCreate.mockResolvedValue({
        id: 'sub_new',
        short_url: 'https://rzp.io/i/abc',
      });
    });

    it('schedules the first charge at the end of the paid period', async () => {
      const end = new Date(Date.now() + 10 * DAY);
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ current_period_end: end }),
      );

      const setup = await service.enable('acc-1');

      const args = rzpMock.subsCreate.mock.calls[0][0];
      expect(args.start_at).toBe(Math.floor(end.getTime() / 1000));
      expect(args.plan_id).toBe('plan_rzp_1');
      expect(args.notes).toMatchObject({
        kind: 'plan_autopay',
        userId: 'owner-1',
      });
      expect(setup).toMatchObject({
        subscriptionId: 'sub_new',
        shortUrl: 'https://rzp.io/i/abc',
        amountPaise: 30000,
        firstChargeAt: end.toISOString(),
      });
      expect(prisma.user_subscriptions.update).toHaveBeenCalledWith({
        where: { user_id: 'owner-1' },
        data: { razorpay_autopay_id: 'sub_new', autopay_status: 'pending' },
      });
    });

    it('refuses when autopay is already on', async () => {
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ autopay_status: 'active', razorpay_autopay_id: 'sub_old' }),
      );
      await expect(service.enable('acc-1')).rejects.toBeInstanceOf(
        HttpException,
      );
      expect(rzpMock.subsCreate).not.toHaveBeenCalled();
    });

    it('refuses an invoiced plan', async () => {
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ subscription_plans: { ...STARTER, name: 'ENTERPRISE' } }),
      );
      await expect(service.enable('acc-1')).rejects.toBeInstanceOf(
        HttpException,
      );
    });

    it('cancels an abandoned earlier mandate before creating a new one', async () => {
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ autopay_status: 'pending', razorpay_autopay_id: 'sub_old' }),
      );
      rzpMock.subsCancel.mockResolvedValue({});
      await service.enable('acc-1');
      expect(rzpMock.subsCancel).toHaveBeenCalledWith('sub_old', false);
    });
  });

  describe('verify', () => {
    const sign = (pay: string, sub: string) =>
      createHmac('sha256', KEY_SECRET).update(`${pay}|${sub}`).digest('hex');

    it("checks Razorpay's <payment_id>|<subscription_id> signature", () => {
      expect(
        verifySubscriptionSignature(
          'pay_1',
          'sub_1',
          sign('pay_1', 'sub_1'),
          KEY_SECRET,
        ),
      ).toBe(true);
      expect(
        verifySubscriptionSignature(
          'pay_1',
          'sub_2',
          sign('pay_1', 'sub_1'),
          KEY_SECRET,
        ),
      ).toBe(false);
    });

    it("refuses a genuine signature for a mandate that is not this workspace's", async () => {
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ razorpay_autopay_id: 'sub_mine' }),
      );
      await expect(
        service.verify('acc-1', {
          subscriptionId: 'sub_other',
          paymentId: 'pay_1',
          signature: sign('pay_1', 'sub_other'),
        }),
      ).rejects.toBeInstanceOf(HttpException);
      expect(prisma.user_subscriptions.updateMany).not.toHaveBeenCalled();
    });

    it('switches on an authorised mandate', async () => {
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ razorpay_autopay_id: 'sub_mine', autopay_status: 'pending' }),
      );
      rzpMock.subsFetch.mockResolvedValue({
        id: 'sub_mine',
        status: 'authenticated',
        paid_count: 0,
        notes: { userId: 'owner-1' },
      });
      await service.verify('acc-1', {
        subscriptionId: 'sub_mine',
        paymentId: 'pay_1',
        signature: sign('pay_1', 'sub_mine'),
      });
      expect(prisma.user_subscriptions.updateMany).toHaveBeenCalledWith({
        where: { user_id: 'owner-1', razorpay_autopay_id: 'sub_mine' },
        data: { autopay_status: 'active' },
      });
    });
  });

  describe('disable', () => {
    beforeEach(() => {
      prisma.user_subscriptions.findUnique.mockResolvedValue(
        row({ autopay_status: 'active', razorpay_autopay_id: 'sub_live' }),
      );
    });

    it('cancels at Razorpay, then clears the mandate and keeps the period', async () => {
      rzpMock.subsCancel.mockResolvedValue({});
      await service.disable('acc-1');
      expect(rzpMock.subsCancel).toHaveBeenCalledWith('sub_live', false);
      const write = prisma.user_subscriptions.updateMany.mock.calls[0][0];
      expect(write.data).toEqual({
        razorpay_autopay_id: null,
        autopay_status: null,
      });
    });

    it('does NOT report off while Razorpay can still charge', async () => {
      rzpMock.subsCancel.mockRejectedValue({ statusCode: 500 });
      rzpMock.subsFetch.mockResolvedValue({ id: 'sub_live', status: 'active' });
      await expect(service.disable('acc-1')).rejects.toBeInstanceOf(
        HttpException,
      );
      expect(prisma.user_subscriptions.updateMany).not.toHaveBeenCalled();
    });

    it('treats a mandate Razorpay already ended as off', async () => {
      rzpMock.subsCancel.mockRejectedValue({ statusCode: 400 });
      rzpMock.subsFetch.mockResolvedValue({
        id: 'sub_live',
        status: 'cancelled',
      });
      await service.disable('acc-1');
      expect(prisma.user_subscriptions.updateMany).toHaveBeenCalled();
    });
  });

  describe('webhooks', () => {
    const start = Math.floor(Date.UTC(2026, 11, 5) / 1000);
    const end = Math.floor(Date.UTC(2027, 0, 5) / 1000);
    const sub = {
      id: 'sub_live',
      plan_id: 'plan_rzp_1',
      status: 'active',
      current_start: start,
      current_end: end,
    };

    beforeEach(() => {
      prisma.user_subscriptions.findFirst.mockResolvedValue({
        user_id: 'owner-1',
        current_period_end: new Date(),
      });
    });

    it('a renewal lands active, with the period Razorpay billed, trial untouched', async () => {
      await service.handleWebhook('subscription.charged', {
        subscription: { entity: sub },
        payment: {
          entity: {
            id: 'pay_9',
            order_id: 'order_9',
            status: 'captured',
            amount: 30000,
          },
        },
      });
      const write = prisma.user_subscriptions.updateMany.mock.calls[0][0];
      expect(write.where).toEqual({
        user_id: 'owner-1',
        razorpay_autopay_id: 'sub_live',
      });
      expect(write.data).toMatchObject({
        status: 'active',
        current_period_start: new Date(start * 1000),
        current_period_end: new Date(end * 1000),
        razorpay_subscription_id: 'order_9',
        autopay_status: 'active',
      });
      expect(write.data).not.toHaveProperty('trial_start_at');
      expect(write.data).not.toHaveProperty('trial_end_at');
    });

    it('a renewal leaves a receipt (migration 118), and a failed receipt changes nothing', async () => {
      const charged = {
        subscription: { entity: sub },
        payment: {
          entity: {
            id: 'pay_9',
            order_id: 'order_9',
            status: 'captured',
            amount: 30000,
            currency: 'INR',
          },
        },
      };
      await service.handleWebhook('subscription.charged', charged);
      expect(prisma.billing_payments.createMany.mock.calls[0][0]).toMatchObject({
        skipDuplicates: true,
        data: [
          {
            account_id: 'acc-1',
            gateway_payment_id: 'pay_9',
            kind: 'renewal',
            plan_name: 'STARTER',
            amount_minor: 30000n,
            period_start: new Date(start * 1000),
          },
        ],
      });

      prisma.subscription_plans.findUnique.mockRejectedValueOnce(new Error('db'));
      await expect(
        service.handleWebhook('subscription.charged', charged),
      ).resolves.toBeUndefined();
    });

    it('ignores a renewal whose amount is not the authorised price', async () => {
      await service.handleWebhook('subscription.charged', {
        subscription: { entity: sub },
        payment: { entity: { id: 'pay_9', status: 'captured', amount: 100 } },
      });
      expect(prisma.user_subscriptions.updateMany).not.toHaveBeenCalled();
    });

    it('a cancelled mandate returns to manual pay without touching the period', async () => {
      await service.handleWebhook('subscription.cancelled', {
        subscription: { entity: sub },
      });
      const write = prisma.user_subscriptions.updateMany.mock.calls[0][0];
      expect(write.data).toEqual({
        razorpay_autopay_id: null,
        autopay_status: null,
      });
    });

    it('a failed renewal being retried is dunning (past_due), not lapse', async () => {
      await service.handleWebhook('subscription.pending', {
        subscription: { entity: sub },
      });
      expect(
        prisma.user_subscriptions.updateMany.mock.calls[0][0].data,
      ).toEqual({ status: 'past_due' });
    });

    it('cancels a mandate we no longer track instead of honouring it', async () => {
      prisma.user_subscriptions.findFirst.mockResolvedValue(null);
      rzpMock.subsCancel.mockResolvedValue({});
      await service.handleWebhook('subscription.authenticated', {
        subscription: { entity: sub },
      });
      expect(rzpMock.subsCancel).toHaveBeenCalledWith('sub_live', false);
      expect(prisma.user_subscriptions.updateMany).not.toHaveBeenCalled();
    });
  });
});
