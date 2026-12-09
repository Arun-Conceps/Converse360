-- 118: billing_payments — a record of money that actually arrived for a plan.
--
-- Before this, revenue was DERIVED (plan price x subscription): there was no
-- history, so "show me my invoices" had nothing to read. This table is
-- written by every place that already decides "money arrived ⇒ active"
-- (confirm-payment, the Razorpay order webhook, autopay's
-- subscription.charged, Stripe checkout.session.completed). It changes
-- nothing about entitlement — user_subscriptions remains the authority —
-- and it starts empty: earlier payments are not recoverable.
--
-- AI credit top-ups are NOT copied here; ai_credit_orders already records
-- them (with amount_minor) and the history endpoint reads both.
--
-- Money is BIGINT minor units, like ai_credit_orders and Ads Manager.
-- Idempotent on (gateway, gateway_payment_id): the browser callback and
-- the webhook both record the same payment, and exactly one row results.
--
-- Read only through apps/api (owner/admin), so RLS is on with ZERO
-- policies and rights revoked, like admin_audit_log.

CREATE TABLE IF NOT EXISTS public.billing_payments (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id         uuid NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
  payer_user_id      uuid,
  gateway            text NOT NULL CHECK (gateway IN ('razorpay', 'stripe')),
  gateway_payment_id text NOT NULL,
  gateway_order_id   text,
  kind               text NOT NULL DEFAULT 'plan' CHECK (kind IN ('plan', 'renewal')),
  plan_id            uuid,
  plan_name          text,
  billing_cycle      text CHECK (billing_cycle IS NULL OR billing_cycle IN ('monthly', 'yearly')),
  amount_minor       bigint NOT NULL CHECK (amount_minor >= 0),
  currency           text NOT NULL DEFAULT 'INR' CHECK (currency ~ '^[A-Z]{3}$'),
  period_start       timestamptz,
  period_end         timestamptz,
  paid_at            timestamptz NOT NULL DEFAULT now(),
  created_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT billing_payments_gateway_payment_key UNIQUE (gateway, gateway_payment_id)
);

CREATE INDEX IF NOT EXISTS idx_billing_payments_account
  ON public.billing_payments (account_id, paid_at DESC);

ALTER TABLE public.billing_payments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.billing_payments FROM anon, authenticated;
