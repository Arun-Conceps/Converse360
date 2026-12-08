-- ============================================================
-- 112: C2.0 mobile operations — campaign approval, CSAT, availability
--
-- Three additive pieces the three-role mobile app needs and the backend
-- did not have. Nothing existing changes behaviour unless a workspace
-- switches approval on; every new table is empty until then.
--
-- 1. CAMPAIGN APPROVAL
--    `campaign_policies.approval_mode` per workspace:
--      'off'      (default) — a broadcast is queued the moment it is created,
--                 exactly as before.
--      'agents'   — a broadcast created by an agent waits in
--                 'pending_approval' until an admin or owner approves it.
--      'everyone' — every broadcast waits, and the creator may not approve
--                 their own (separation of duties).
--    `broadcast_approvals` is the append-only decision log. A broadcast
--    waiting for approval is NOT counted against the plan's broadcast
--    quota and is NOT seen by the scheduler or the recovery sweep, both of
--    which select explicit statuses that 'pending_approval' is not one of.
--    The public v1 API is unaffected: an API key is a technical scope, not
--    a person who can be asked for approval.
--
-- 2. CSAT
--    `conversation_csat` is one row per rating request. The request is a
--    three-button message whose button ids are `c360csat:<request id>:<score>`;
--    a trigger on `messages` records the tap from whichever channel webhook
--    stored it, so no channel code needs to know about ratings. The trigger
--    only accepts a tap that arrives on the SAME conversation the request
--    was sent to, from the customer side, and only the first one.
--
-- 3. AGENT AVAILABILITY
--    online / away / busy / offline on the MEMBERSHIP, because an agency
--    member can be online for one client and offline for another.
--
-- RLS: the two policy/log tables are API-only (RLS on, zero policies, like
-- admin_audit_log). conversation_csat is readable by workspace members.
-- Idempotent.
-- ============================================================

-- 1a. Broadcast states -----------------------------------------------------
ALTER TABLE public.broadcasts DROP CONSTRAINT IF EXISTS broadcasts_status_check;
ALTER TABLE public.broadcasts
  ADD CONSTRAINT broadcasts_status_check
  CHECK (status = ANY (ARRAY[
    'draft'::text, 'pending_approval'::text, 'rejected'::text,
    'queued'::text, 'scheduled'::text, 'sending'::text,
    'sent'::text, 'failed'::text, 'cancelled'::text
  ]));

CREATE INDEX IF NOT EXISTS idx_broadcasts_pending_approval
  ON public.broadcasts (account_id, created_at DESC)
  WHERE status = 'pending_approval';

-- 1b. Per-workspace policy --------------------------------------------------
CREATE TABLE IF NOT EXISTS public.campaign_policies (
  account_id     UUID PRIMARY KEY REFERENCES public.accounts (id) ON DELETE CASCADE,
  approval_mode  TEXT NOT NULL DEFAULT 'off',
  updated_by     UUID,
  updated_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT campaign_policies_mode_check
    CHECK (approval_mode IN ('off', 'agents', 'everyone'))
);
ALTER TABLE public.campaign_policies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.campaign_policies FROM anon, authenticated;

-- 1c. Decision log ----------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.broadcast_approvals (
  id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id     UUID NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  broadcast_id   UUID NOT NULL REFERENCES public.broadcasts (id) ON DELETE CASCADE,
  decision       TEXT NOT NULL,
  actor_user_id  UUID,
  reason         TEXT,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT broadcast_approvals_decision_check
    CHECK (decision IN ('submitted', 'approved', 'rejected', 'cancelled')),
  CONSTRAINT broadcast_approvals_reason_len
    CHECK (reason IS NULL OR char_length(reason) <= 500)
);
CREATE INDEX IF NOT EXISTS idx_broadcast_approvals_broadcast
  ON public.broadcast_approvals (broadcast_id, created_at);
ALTER TABLE public.broadcast_approvals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.broadcast_approvals FROM anon, authenticated;

-- 2. CSAT ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.conversation_csat (
  id               UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id       UUID NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  conversation_id  UUID NOT NULL REFERENCES public.conversations (id) ON DELETE CASCADE,
  contact_id       UUID,
  -- Who the rating is about: the assignee when it was asked for.
  agent_user_id    UUID,
  requested_by     UUID,
  requested_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
  score            SMALLINT,
  rated_at         TIMESTAMPTZ,
  CONSTRAINT conversation_csat_score_check CHECK (score IS NULL OR score BETWEEN 1 AND 5)
);
CREATE INDEX IF NOT EXISTS idx_conversation_csat_account
  ON public.conversation_csat (account_id, requested_at DESC);
CREATE INDEX IF NOT EXISTS idx_conversation_csat_conversation
  ON public.conversation_csat (conversation_id, requested_at DESC);

ALTER TABLE public.conversation_csat ENABLE ROW LEVEL SECURITY;
REVOKE INSERT, UPDATE, DELETE ON public.conversation_csat FROM anon, authenticated;
DROP POLICY IF EXISTS conversation_csat_select_member ON public.conversation_csat;
CREATE POLICY conversation_csat_select_member ON public.conversation_csat
  FOR SELECT TO authenticated
  USING (public.is_account_member(account_id));

CREATE OR REPLACE FUNCTION public.record_csat_reply()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  parts TEXT[];
  req_id UUID;
  s SMALLINT;
BEGIN
  parts := string_to_array(NEW.interactive_reply_id, ':');
  IF array_length(parts, 1) <> 3 OR parts[3] !~ '^[1-5]$'
     OR parts[2] !~ '^[0-9a-fA-F-]{36}$' THEN
    RETURN NEW;
  END IF;
  req_id := parts[2]::uuid;
  s := parts[3]::smallint;

  -- Same conversation, first tap only.
  UPDATE public.conversation_csat
     SET score = s, rated_at = COALESCE(NEW.created_at, now())
   WHERE id = req_id
     AND conversation_id = NEW.conversation_id
     AND score IS NULL;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.record_csat_reply() FROM PUBLIC;

DROP TRIGGER IF EXISTS trg_messages_csat_reply ON public.messages;
CREATE TRIGGER trg_messages_csat_reply
  AFTER INSERT ON public.messages
  FOR EACH ROW
  WHEN (NEW.interactive_reply_id LIKE 'c360csat:%'
        AND NEW.sender_type IN ('customer', 'contact'))
  EXECUTE FUNCTION public.record_csat_reply();

-- 3. Availability -------------------------------------------------------------
ALTER TABLE public.account_members
  ADD COLUMN IF NOT EXISTS availability TEXT NOT NULL DEFAULT 'online',
  ADD COLUMN IF NOT EXISTS availability_at TIMESTAMPTZ;
ALTER TABLE public.account_members
  DROP CONSTRAINT IF EXISTS account_members_availability_check;
ALTER TABLE public.account_members
  ADD CONSTRAINT account_members_availability_check
  CHECK (availability IN ('online', 'away', 'busy', 'offline'));
