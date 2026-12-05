-- ============================================================
-- Plan autopay (Razorpay recurring subscriptions).
--
-- Until now a plan was paid MANUALLY: one Razorpay order per period, and
-- the subscription sweep lapses the row once the period it bought ends.
-- Autopay adds the other mode: the owner authorises a card / UPI mandate
-- once, and Razorpay charges every cycle by itself.
--
-- WHY NEW COLUMNS RATHER THAN REUSING `razorpay_subscription_id`
--
--   That column already means "the order that bought the CURRENT period"
--   (confirm-payment and the payment webhook use it for idempotency, and
--   the sweep tells manual rows from gateway rows by its `order_` prefix).
--   Autopay can be switched on while a manually paid period is still
--   running, and switched off again while an autopaid period is running.
--   Keeping the mandate in its own column means neither switch rewrites
--   what paid for the period the customer is in right now.
--
--   autopay_status  NULL       = manual pay (the default, and what OFF means)
--                   'pending'  = mandate created, owner has not authorised it
--                   'active'   = authorised; Razorpay will charge each cycle
--                   'halted'   = Razorpay gave up after failed retries;
--                                the owner must pay manually or re-enable
-- ============================================================

ALTER TABLE public.user_subscriptions
  ADD COLUMN IF NOT EXISTS razorpay_autopay_id text,
  ADD COLUMN IF NOT EXISTS autopay_status text;

ALTER TABLE public.user_subscriptions
  DROP CONSTRAINT IF EXISTS user_subscriptions_autopay_status_check;
ALTER TABLE public.user_subscriptions
  ADD CONSTRAINT user_subscriptions_autopay_status_check
  CHECK (autopay_status IS NULL OR autopay_status IN ('pending', 'active', 'halted'));

-- A mandate belongs to exactly one subscription row; webhooks look it up.
CREATE UNIQUE INDEX IF NOT EXISTS idx_user_subscriptions_autopay_id
  ON public.user_subscriptions (razorpay_autopay_id)
  WHERE razorpay_autopay_id IS NOT NULL;

COMMENT ON COLUMN public.user_subscriptions.razorpay_autopay_id IS
  'Razorpay subscription (sub_...) carrying the autopay mandate. NULL = manual pay. Distinct from razorpay_subscription_id, which records what paid for the current period.';
COMMENT ON COLUMN public.user_subscriptions.autopay_status IS
  'NULL = manual pay; pending = awaiting mandate authorisation; active = Razorpay charges each cycle; halted = retries exhausted.';

-- ============================================================
-- razorpay_plan_map — which Razorpay Plan entity charges which of ours.
--
-- A Razorpay subscription needs a Razorpay Plan with a FIXED amount. Our
-- prices are edited live from the admin panel, so the map is keyed by the
-- amount too: a price change mints a new Razorpay plan for new mandates,
-- and existing mandates keep charging the price they were authorised at
-- (which is what the customer agreed to). Renewal webhooks verify the
-- charged amount against THIS row, not against today's price — otherwise
-- the first renewal after a price edit would be rejected as a mismatch.
--
-- Server-only, like admin_audit_log: RLS on with ZERO policies and rights
-- revoked. Nothing in a browser needs it.
-- ============================================================
CREATE TABLE IF NOT EXISTS public.razorpay_plan_map (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id           uuid NOT NULL REFERENCES public.subscription_plans(id) ON DELETE CASCADE,
  billing_cycle     text NOT NULL CHECK (billing_cycle IN ('monthly', 'yearly')),
  amount_paise      bigint NOT NULL CHECK (amount_paise > 0),
  razorpay_plan_id  text NOT NULL UNIQUE,
  created_at        timestamptz NOT NULL DEFAULT now(),
  UNIQUE (plan_id, billing_cycle, amount_paise)
);

ALTER TABLE public.razorpay_plan_map ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.razorpay_plan_map FROM anon, authenticated;

-- ============================================================
-- Close the browser write path on user_subscriptions.
--
-- Migration 044 created `user_subscriptions_update_own` ("users can
-- update limited fields") with no column restriction at all, so any
-- signed-in owner could PATCH their own row through PostgREST:
-- status = 'active', current_period_end = '2099-01-01', and the workspace
-- is paid for ever. Nothing in apps/web, apps/mobile or apps/mobile_flutter
-- writes this table from the client — every write goes through apps/api
-- or the admin panel over a server connection — so the policy is dropped
-- rather than narrowed. With autopay columns on the row it would also let
-- a client fake an authorised mandate.
-- ============================================================
DROP POLICY IF EXISTS user_subscriptions_update_own ON public.user_subscriptions;
