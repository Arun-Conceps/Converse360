-- ============================================================
-- 113: member suspension, campaign spend controls, workspace audit log
--
-- 1. SUSPENSION (C2.0 handoff M02)
--    `account_members.suspended_at` pauses ONE membership without deleting
--    it: their name stays on the conversations, notes and campaigns they
--    touched, and reactivating restores the same role.
--
--    ⚠️ The enforcement is `is_account_member()`, the helper behind every
--    RLS policy (and, through `storage_account_folder_ok`, the storage
--    buckets). Adding `suspended_at IS NULL` there is what makes a
--    suspension real for the browser. The BODY changes; the SIGNATURE does
--    not — the comment on the function says why that matters. apps/api
--    enforces it separately in `resolveActiveWorkspace`, because Prisma
--    does not go through RLS.
--
--    An owner cannot be suspended (there would be nobody left to undo it),
--    nobody suspends themselves, and only the owner may suspend an admin.
--    Those rules live in the API (AccountMembersController), the only
--    writer of this column.
--
-- 2. SPEND CONTROLS (C03 "budget / send permission checks")
--    campaign_policies.approval_above_recipients — a campaign to more
--    people than this needs approval whatever the approval mode or the
--    creator's role. NULL = no threshold.
--    campaign_policies.max_recipients — a hard ceiling per campaign.
--    NULL = no ceiling. Message volume is already capped by the plan.
--
-- 3. AUDIT (M02 "every role change and removal must emit an audit event")
--    `account_audit_events`: append-only, API-written, readable by the
--    workspace's admins. No foreign keys on actor/target, like
--    admin_audit_log, so an event outlives the person it describes.
--
-- Idempotent. Depends on 112 (campaign_policies).
-- ============================================================

-- 1. Suspension ------------------------------------------------------------------
ALTER TABLE public.account_members
  ADD COLUMN IF NOT EXISTS suspended_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS suspended_by UUID;

CREATE OR REPLACE FUNCTION public.is_account_member(
  target_account_id UUID,
  min_role account_role_enum DEFAULT 'viewer'
) RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM account_members m
    WHERE m.user_id = auth.uid()
      AND m.account_id = target_account_id
      AND m.suspended_at IS NULL
      AND CASE m.role
            WHEN 'owner'  THEN 4
            WHEN 'admin'  THEN 3
            WHEN 'agent'  THEN 2
            WHEN 'viewer' THEN 1
          END
        >=
          CASE min_role
            WHEN 'owner'  THEN 4
            WHEN 'admin'  THEN 3
            WHEN 'agent'  THEN 2
            WHEN 'viewer' THEN 1
          END
  );
$$;

ALTER FUNCTION public.is_account_member(UUID, account_role_enum) OWNER TO postgres;
GRANT EXECUTE ON FUNCTION public.is_account_member(UUID, account_role_enum)
  TO authenticated, service_role;

COMMENT ON FUNCTION public.is_account_member(UUID, account_role_enum) IS
  'Does auth.uid() hold an ACTIVE (not suspended, migration 113) membership in target_account_id with at least min_role? Reads account_members (migration 095). The authorization behind every RLS policy — change the body, never the signature.';

-- 2. Spend controls -----------------------------------------------------------------
ALTER TABLE public.campaign_policies
  ADD COLUMN IF NOT EXISTS approval_above_recipients INTEGER,
  ADD COLUMN IF NOT EXISTS max_recipients INTEGER;
ALTER TABLE public.campaign_policies
  DROP CONSTRAINT IF EXISTS campaign_policies_limits_check;
ALTER TABLE public.campaign_policies
  ADD CONSTRAINT campaign_policies_limits_check CHECK (
    (approval_above_recipients IS NULL OR approval_above_recipients >= 1)
    AND (max_recipients IS NULL OR max_recipients >= 1)
  );

-- 3. Audit ------------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.account_audit_events (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id      UUID NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  actor_user_id   UUID,
  action          TEXT NOT NULL,
  target_user_id  UUID,
  summary         TEXT NOT NULL,
  detail          JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT account_audit_events_summary_len CHECK (char_length(summary) <= 500)
);
CREATE INDEX IF NOT EXISTS idx_account_audit_events_account
  ON public.account_audit_events (account_id, created_at DESC);

ALTER TABLE public.account_audit_events ENABLE ROW LEVEL SECURITY;
REVOKE INSERT, UPDATE, DELETE ON public.account_audit_events FROM anon, authenticated;
DROP POLICY IF EXISTS account_audit_events_select_admin ON public.account_audit_events;
CREATE POLICY account_audit_events_select_admin ON public.account_audit_events
  FOR SELECT TO authenticated
  USING (public.is_account_member(account_id, 'admin'));
