-- ============================================================
-- 114: per-membership capabilities — the C2.0 three-role model
--
-- The handoff defines three workspaces (Management, Agent, Campaign
-- Manager) and says "fine-grained permissions are authoritative; labels
-- alone never grant access" and "a single user may hold multiple
-- authorized roles". The base role (owner/admin/agent/viewer, enum
-- account_role_enum, behind every RLS policy) is NOT changed. Two grants
-- are layered on top, per membership:
--
--   campaign_manager   may create, schedule and cancel campaigns
--                      (broadcasts). Owners and admins always may.
--                      Agents may NOT by default — the handoff's
--                      "Create broadcasts: Agent — No by default".
--   campaign_approver  may approve / reject campaigns waiting for
--                      approval ("Approve spend / launch: Campaign
--                      Manager — if separately approved").
--
-- Granted by an admin or the owner through the API (which refuses a
-- grant to yourself — nobody elevates their own access) and audited in
-- account_audit_events. Enforced by apps/api; the browser cannot write
-- this column because broadcast creation already goes through the API.
-- Idempotent.
-- ============================================================

ALTER TABLE public.account_members
  ADD COLUMN IF NOT EXISTS capabilities TEXT[] NOT NULL DEFAULT '{}';

ALTER TABLE public.account_members
  DROP CONSTRAINT IF EXISTS account_members_capabilities_check;
ALTER TABLE public.account_members
  ADD CONSTRAINT account_members_capabilities_check
  CHECK (capabilities <@ ARRAY['campaign_manager', 'campaign_approver']::text[]);
