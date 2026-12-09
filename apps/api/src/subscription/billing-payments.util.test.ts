/* eslint-disable @typescript-eslint/no-unsafe-assignment, @typescript-eslint/no-unsafe-member-access */
import { describe, expect, it, vi } from 'vitest';
import {
  cleanCurrency,
  listBillingHistory,
  receiptNumber,
  recordBillingPayment,
  toMinor,
} from './billing-payments.util';

const base = {
  accountId: 'acc',
  gateway: 'razorpay' as const,
  paymentId: 'pay_1',
  amountMinor: 29900,
};

describe('recordBillingPayment', () => {
  it('is idempotent on the gateway payment id', async () => {
    const createMany = vi.fn().mockResolvedValue({ count: 1 });
    await recordBillingPayment(
      { billing_payments: { createMany } } as never,
      base,
    );
    const arg = createMany.mock.calls[0][0];
    expect(arg.skipDuplicates).toBe(true);
    expect(arg.data[0]).toMatchObject({
      account_id: 'acc',
      gateway_payment_id: 'pay_1',
      amount_minor: 29900n,
      currency: 'INR',
      kind: 'plan',
    });
  });

  it('never throws: a payment still counts when the receipt fails', async () => {
    const createMany = vi.fn().mockRejectedValue(new Error('db down'));
    await expect(
      recordBillingPayment({ billing_payments: { createMany } } as never, base),
    ).resolves.toBe(false);
  });

  it('refuses a fractional or negative amount (minor units only)', async () => {
    const createMany = vi.fn();
    const p = { billing_payments: { createMany } } as never;
    expect(await recordBillingPayment(p, { ...base, amountMinor: 299.5 })).toBe(
      false,
    );
    expect(await recordBillingPayment(p, { ...base, amountMinor: -1 })).toBe(
      false,
    );
    expect(createMany).not.toHaveBeenCalled();
  });

  it('drops an unknown billing cycle rather than storing it', async () => {
    const createMany = vi.fn().mockResolvedValue({ count: 1 });
    await recordBillingPayment({ billing_payments: { createMany } } as never, {
      ...base,
      billingCycle: 'weekly',
    });
    expect(createMany.mock.calls[0][0].data[0].billing_cycle).toBeNull();
  });
});

describe('helpers', () => {
  it('cleans currency codes', () => {
    expect(cleanCurrency('usd')).toBe('USD');
    expect(cleanCurrency('rupees')).toBe('INR');
    expect(cleanCurrency(undefined)).toBe('INR');
  });
  it('parses minor units', () => {
    expect(toMinor('50000')).toBe(50000n);
    expect(toMinor(12n)).toBe(12n);
    expect(toMinor('1.5')).toBeNull();
  });
  it('makes a stable, readable receipt number', () => {
    expect(
      receiptNumber(
        new Date('2026-12-09T10:00:00Z'),
        'ab12cd34-0000-0000-0000-000000000000',
      ),
    ).toBe('C360-202612-AB12CD34');
  });
});

describe('listBillingHistory', () => {
  it('scopes both reads to the workspace and merges newest first', async () => {
    const plans = vi.fn().mockResolvedValue([
      {
        id: '11111111-0000-0000-0000-000000000000',
        kind: 'plan',
        plan_name: 'GROWTH',
        billing_cycle: 'monthly',
        amount_minor: 99900n,
        currency: 'INR',
        gateway: 'razorpay',
        gateway_payment_id: 'pay_a',
        period_start: null,
        period_end: null,
        paid_at: new Date('2026-12-01T00:00:00Z'),
      },
    ]);
    const credits = vi.fn().mockResolvedValue([
      {
        id: '22222222-0000-0000-0000-000000000000',
        credits: 1000,
        amount_minor: 49900n,
        currency: 'INR',
        gateway: 'razorpay',
        gateway_payment_id: 'pay_b',
        credited_at: new Date('2026-12-05T00:00:00Z'),
      },
    ]);
    const out = await listBillingHistory(
      {
        billing_payments: { findMany: plans },
        ai_credit_orders: { findMany: credits },
      } as never,
      'acc',
    );
    expect(plans.mock.calls[0][0].where).toEqual({ account_id: 'acc' });
    expect(credits.mock.calls[0][0].where).toMatchObject({ account_id: 'acc' });
    expect(out.map((i) => i.kind)).toEqual(['ai_credits', 'plan']);
    expect(out[1]).toMatchObject({
      description: 'GROWTH (monthly)',
      amount_minor: 99900,
    });
  });
});
