/**
 * Campaign preflight arithmetic (migration 115, C2.0 handoff C02 step 4).
 *
 * ⚠️ The cost is an ESTIMATE. Meta bills the customer directly, per
 * delivered template, at a rate that depends on the recipient's country
 * and the template category — we hold neither the invoice nor the rate
 * card. What we can do honestly is multiply the eligible audience by a
 * per-message rate the workspace can set, and refuse a campaign whose
 * estimate exceeds a cap somebody chose. Every screen says "estimated".
 *
 * Money is BIGINT minor units everywhere (₹0.86 → 86), like ads and
 * credits. Pure functions, pinned by campaign-preflight.test.ts.
 */

/**
 * Fallback per-message rate when a workspace has not set one: roughly
 * Meta's India marketing-template rate, in paise. Admins override it in
 * the campaign policy; confirm it against Meta's current rate card.
 */
export const DEFAULT_MESSAGE_RATE_MINOR = 86;
export const DEFAULT_RATE_CURRENCY = 'INR';

export const OBJECTIVES = [
  'promotion',
  'announcement',
  'reminder',
  're_engagement',
  'other',
] as const;
export type Objective = (typeof OBJECTIVES)[number];

export function cleanObjective(raw: unknown): Objective | null | 'bad' {
  if (raw === undefined || raw === null || raw === '') return null;
  return (OBJECTIVES as readonly string[]).includes(raw as string)
    ? (raw as Objective)
    : 'bad';
}

/** A positive whole number of minor units, null for "none", 'bad' otherwise. */
export function cleanMinor(raw: unknown): number | null | 'bad' {
  if (raw === undefined || raw === null || raw === '') return null;
  const n = Number(raw);
  // 1e12 minor units is ₹10 billion: far past any real cap, well inside
  // Number's exact-integer range.
  return Number.isInteger(n) && n >= 1 && n <= 1e12 ? n : 'bad';
}

export function estimateCostMinor(
  recipients: number,
  rateMinor: number | null | undefined,
): number {
  const rate = rateMinor ?? DEFAULT_MESSAGE_RATE_MINOR;
  return Math.max(0, recipients) * Math.max(0, rate);
}

/**
 * "₹2.58" for rupees — the form the phone and web show every other amount
 * in (mobile QA cycle 2, C2-22: Review read "INR 2.58" next to "₹2.58").
 * Other currencies keep their code.
 */
export function formatMinor(minor: number, currency: string): string {
  const amount = (minor / 100).toFixed(2);
  return currency === 'INR' ? `₹${amount}` : `${currency} ${amount}`;
}

/**
 * Why this estimate may not be sent, or null when it may. The author's
 * own cap and the workspace ceiling are separate checks with separate
 * messages: one is "you said so", the other is "an admin said so".
 */
export function spendRefusal(params: {
  estimateMinor: number;
  currency: string;
  spendCapMinor: number | null;
  maxSpendMinor: number | null;
}): string | null {
  const { estimateMinor, currency, spendCapMinor, maxSpendMinor } = params;
  if (spendCapMinor != null && estimateMinor > spendCapMinor) {
    return (
      `The estimated cost ${formatMinor(estimateMinor, currency)} is above ` +
      `your spend cap of ${formatMinor(spendCapMinor, currency)}. Raise the ` +
      'cap or narrow the audience.'
    );
  }
  if (maxSpendMinor != null && estimateMinor > maxSpendMinor) {
    return (
      `The estimated cost ${formatMinor(estimateMinor, currency)} is above ` +
      `your workspace limit of ${formatMinor(maxSpendMinor, currency)} per ` +
      'campaign. Narrow the audience or ask an admin to raise the limit.'
    );
  }
  return null;
}

/**
 * Keep the first contact per phone number. Two contact rows sharing a
 * number are one handset: sending to both bills twice and annoys once
 * more than necessary. Returns the kept list and how many were dropped.
 */
export function dedupeByPhone<T extends { phone: string }>(
  rows: T[],
): { kept: T[]; duplicates: number } {
  const seen = new Set<string>();
  const kept: T[] = [];
  for (const r of rows) {
    const key = r.phone.replace(/\D/g, '');
    if (seen.has(key)) continue;
    seen.add(key);
    kept.push(r);
  }
  return { kept, duplicates: rows.length - kept.length };
}

/** Meta's statuses; anything else means the template cannot send. */
export function templateBlocker(
  status: string | null | undefined,
): string | null {
  const s = (status ?? '').toUpperCase();
  if (s === 'APPROVED') return null;
  if (s === 'PENDING' || s === 'IN_APPEAL')
    return 'This template is still waiting for Meta approval.';
  if (s === 'REJECTED') return 'Meta rejected this template.';
  if (s === 'PAUSED') return 'Meta paused this template for low quality.';
  if (s === 'DISABLED') return 'Meta disabled this template.';
  return 'This template has not been approved by Meta yet.';
}
