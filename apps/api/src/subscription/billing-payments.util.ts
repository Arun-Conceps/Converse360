import { Logger } from '@nestjs/common';
import type { PrismaService } from '../prisma/prisma.service';

/**
 * Payment history (migration 118).
 *
 * ⚠️ RECORDING NEVER DECIDES ANYTHING. Every caller has already decided
 * "money arrived ⇒ active" and written user_subscriptions; this only keeps
 * a receipt. So it never throws: a failed insert is logged and the payment
 * still counts. And it is idempotent on (gateway, gateway_payment_id),
 * because the browser callback and the webhook both report one payment.
 */
export interface PaymentRecord {
  accountId: string;
  payerUserId?: string | null;
  gateway: 'razorpay' | 'stripe';
  paymentId: string;
  orderId?: string | null;
  kind?: 'plan' | 'renewal';
  planId?: string | null;
  planName?: string | null;
  billingCycle?: string | null;
  /** Minor units (paise / cents), exactly as the gateway reports it. */
  amountMinor: number | bigint | string;
  currency?: string | null;
  periodStart?: Date | null;
  periodEnd?: Date | null;
  paidAt?: Date;
}

const logger = new Logger('BillingPayments');

export function cleanCurrency(c: unknown): string {
  const up = typeof c === 'string' ? c.trim().toUpperCase() : '';
  return /^[A-Z]{3}$/.test(up) ? up : 'INR';
}

/** A gateway amount as a non-negative integer of minor units, or null. */
export function toMinor(v: unknown): bigint | null {
  if (typeof v === 'bigint') return v >= 0n ? v : null;
  const n = typeof v === 'string' ? Number(v.trim()) : Number(v);
  if (!Number.isFinite(n) || n < 0 || !Number.isInteger(n)) return null;
  return BigInt(n);
}

export async function recordBillingPayment(
  prisma: Pick<PrismaService, 'billing_payments'>,
  p: PaymentRecord,
): Promise<boolean> {
  const amount = toMinor(p.amountMinor);
  if (!p.paymentId || amount === null) {
    logger.warn(`not recording payment ${p.paymentId || '?'}: bad amount`);
    return false;
  }
  try {
    const r = await prisma.billing_payments.createMany({
      data: [
        {
          account_id: p.accountId,
          payer_user_id: p.payerUserId ?? null,
          gateway: p.gateway,
          gateway_payment_id: p.paymentId,
          gateway_order_id: p.orderId ?? null,
          kind: p.kind ?? 'plan',
          plan_id: p.planId ?? null,
          plan_name: p.planName ?? null,
          billing_cycle:
            p.billingCycle === 'monthly' || p.billingCycle === 'yearly'
              ? p.billingCycle
              : null,
          amount_minor: amount,
          currency: cleanCurrency(p.currency),
          period_start: p.periodStart ?? null,
          period_end: p.periodEnd ?? null,
          paid_at: p.paidAt ?? new Date(),
        },
      ],
      skipDuplicates: true,
    });
    return r.count > 0;
  } catch (err) {
    logger.error(
      `could not record payment ${p.paymentId}: ${err instanceof Error ? err.message : String(err)}`,
    );
    return false;
  }
}

export interface HistoryItem {
  id: string;
  /** What a person reads on the receipt. Stable for a given payment. */
  receipt_number: string;
  kind: 'plan' | 'renewal' | 'ai_credits';
  description: string;
  amount_minor: number;
  currency: string;
  gateway: string;
  gateway_payment_id: string | null;
  period_start: string | null;
  period_end: string | null;
  paid_at: string;
}

export function receiptNumber(paidAt: Date, id: string): string {
  const ym = `${paidAt.getUTCFullYear()}${String(paidAt.getUTCMonth() + 1).padStart(2, '0')}`;
  return `C360-${ym}-${id.replace(/-/g, '').slice(0, 8).toUpperCase()}`;
}

const cycleWord = (c: string | null) =>
  c === 'yearly' ? 'yearly' : c === 'monthly' ? 'monthly' : null;

/**
 * Plan payments and AI credit top-ups for ONE workspace, newest first.
 * Prisma bypasses RLS, so both reads name the account.
 */
export async function listBillingHistory(
  prisma: Pick<PrismaService, 'billing_payments' | 'ai_credit_orders'>,
  accountId: string,
  limit = 100,
): Promise<HistoryItem[]> {
  const [plans, credits] = await Promise.all([
    prisma.billing_payments.findMany({
      where: { account_id: accountId },
      orderBy: { paid_at: 'desc' },
      take: limit,
    }),
    prisma.ai_credit_orders.findMany({
      where: { account_id: accountId, credited_at: { not: null } },
      orderBy: { credited_at: 'desc' },
      take: limit,
      select: {
        id: true,
        credits: true,
        amount_minor: true,
        currency: true,
        gateway: true,
        gateway_payment_id: true,
        credited_at: true,
      },
    }),
  ]);

  const items: HistoryItem[] = [
    ...plans.map((p): HistoryItem => {
      const cycle = cycleWord(p.billing_cycle);
      const plan = p.plan_name ?? 'Plan';
      return {
        id: p.id,
        receipt_number: receiptNumber(p.paid_at, p.id),
        kind: p.kind === 'renewal' ? 'renewal' : 'plan',
        description: `${plan}${cycle ? ` (${cycle})` : ''}${p.kind === 'renewal' ? ' · autopay renewal' : ''}`,
        amount_minor: Number(p.amount_minor),
        currency: p.currency,
        gateway: p.gateway,
        gateway_payment_id: p.gateway_payment_id,
        period_start: p.period_start?.toISOString() ?? null,
        period_end: p.period_end?.toISOString() ?? null,
        paid_at: p.paid_at.toISOString(),
      };
    }),
    ...credits.map((c): HistoryItem => {
      const at = c.credited_at as Date;
      return {
        id: c.id,
        receipt_number: receiptNumber(at, c.id),
        kind: 'ai_credits',
        description: `${c.credits.toLocaleString('en-IN')} AI credits`,
        amount_minor: Number(c.amount_minor),
        currency: c.currency,
        gateway: c.gateway,
        gateway_payment_id: c.gateway_payment_id,
        period_start: null,
        period_end: null,
        paid_at: at.toISOString(),
      };
    }),
  ];
  items.sort((a, b) => b.paid_at.localeCompare(a.paid_at));
  return items.slice(0, limit);
}
