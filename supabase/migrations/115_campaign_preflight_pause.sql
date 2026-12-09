-- ============================================================
-- 115 — Campaign preflight, spend cap and pause (C2.0 handoff C01–C03)
--
-- 1. broadcasts gains what the five-step wizard records:
--      objective              — step 1, what the campaign is for
--      estimated_cost_minor   — step 4, recipients × the workspace's rate,
--                               frozen at submission (BIGINT minor units,
--                               like every other money column here)
--      cost_currency          — the currency that estimate is in
--      spend_cap_minor        — step 4, the author's ceiling; a campaign
--                               whose estimate exceeds it is refused
--      requested_approver_id  — step 5, who the author asked to approve
--                               (a request, not a restriction: any
--                               approver may still decide)
--      paused_at              — set while a running campaign is paused
--
-- 2. 'paused' joins the status list. A paused broadcast is invisible to
--    every sender by construction: recipient jobs only send while the
--    broadcast is 'queued' or 'sending', the recovery sweep and the
--    finaliser select those two statuses, and the scheduler selects
--    'scheduled'. Its pending recipients stay 'pending', which is what
--    lets resume continue exactly where it stopped.
--
-- 3. campaign_policies gains the workspace's cost model:
--      message_rate_minor  — estimated Meta charge per message (NULL = the
--                            API default). An ESTIMATE: Meta bills the
--                            customer directly and per-country rates vary.
--      rate_currency       — currency of that rate
--      max_spend_minor     — workspace ceiling on one campaign's estimate
--
-- 4. broadcast_approvals records pause/resume alongside the decisions, so
--    the approval & dispatch log the handoff asks for is one table.
--
-- 5. notifications gains 'campaign_approval' so the requested approver
--    hears about it.
--
-- Idempotent. Depends on 112/113.
-- ============================================================

ALTER TABLE public.broadcasts
  ADD COLUMN IF NOT EXISTS objective              TEXT,
  ADD COLUMN IF NOT EXISTS estimated_cost_minor   BIGINT,
  ADD COLUMN IF NOT EXISTS cost_currency          TEXT,
  ADD COLUMN IF NOT EXISTS spend_cap_minor        BIGINT,
  ADD COLUMN IF NOT EXISTS requested_approver_id  UUID,
  ADD COLUMN IF NOT EXISTS paused_at              TIMESTAMPTZ;

ALTER TABLE public.broadcasts DROP CONSTRAINT IF EXISTS broadcasts_objective_check;
ALTER TABLE public.broadcasts
  ADD CONSTRAINT broadcasts_objective_check CHECK (
    objective IS NULL OR objective IN
      ('promotion', 'announcement', 'reminder', 're_engagement', 'other')
  );

ALTER TABLE public.broadcasts DROP CONSTRAINT IF EXISTS broadcasts_money_check;
ALTER TABLE public.broadcasts
  ADD CONSTRAINT broadcasts_money_check CHECK (
    (estimated_cost_minor IS NULL OR estimated_cost_minor >= 0)
    AND (spend_cap_minor IS NULL OR spend_cap_minor > 0)
  );

ALTER TABLE public.broadcasts DROP CONSTRAINT IF EXISTS broadcasts_status_check;
ALTER TABLE public.broadcasts
  ADD CONSTRAINT broadcasts_status_check
  CHECK (status = ANY (ARRAY[
    'draft'::text, 'pending_approval'::text, 'rejected'::text,
    'queued'::text, 'scheduled'::text, 'sending'::text, 'paused'::text,
    'sent'::text, 'failed'::text, 'cancelled'::text
  ]));

ALTER TABLE public.campaign_policies
  ADD COLUMN IF NOT EXISTS message_rate_minor BIGINT,
  ADD COLUMN IF NOT EXISTS rate_currency      TEXT NOT NULL DEFAULT 'INR',
  ADD COLUMN IF NOT EXISTS max_spend_minor    BIGINT;

ALTER TABLE public.campaign_policies DROP CONSTRAINT IF EXISTS campaign_policies_money_check;
ALTER TABLE public.campaign_policies
  ADD CONSTRAINT campaign_policies_money_check CHECK (
    (message_rate_minor IS NULL OR message_rate_minor >= 0)
    AND (max_spend_minor IS NULL OR max_spend_minor > 0)
    AND rate_currency ~ '^[A-Z]{3}$'
  );

ALTER TABLE public.broadcast_approvals
  DROP CONSTRAINT IF EXISTS broadcast_approvals_decision_check;
ALTER TABLE public.broadcast_approvals
  ADD CONSTRAINT broadcast_approvals_decision_check
  CHECK (decision IN
    ('submitted', 'approved', 'rejected', 'cancelled', 'paused', 'resumed'));

ALTER TABLE public.notifications DROP CONSTRAINT IF EXISTS notifications_type_check;
ALTER TABLE public.notifications
  ADD CONSTRAINT notifications_type_check
  CHECK (type IN
    ('conversation_assigned', 'automation', 'note_mention', 'campaign_approval'));
