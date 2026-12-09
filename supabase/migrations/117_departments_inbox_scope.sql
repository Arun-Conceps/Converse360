-- ============================================================
-- 117 — Departments and inbox scope (C2.0 handoff M02 / A01)
--
-- "Department and team scoping; no unrestricted customer list" and
-- "Tenant and department restrictions are tested at API and data layers."
--
-- 1. departments: named groups per workspace (Sales, Support, …).
-- 2. account_members.department_id + inbox_scope:
--      'all'         every chat in the workspace (DEFAULT — nothing changes
--                    for anybody until an admin restricts them)
--      'department'  chats routed to their department, chats routed to no
--                    department yet (the shared queue — otherwise a new
--                    chat would be visible to nobody but admins), and
--                    chats assigned to them
--      'assigned'    only chats assigned to them
--    Owners and admins always see everything, whatever their scope says:
--    they manage the scopes, and locking an admin out of a chat they are
--    responsible for helps nobody.
-- 3. conversations.department_id: where a chat is routed.
-- 4. can_see_conversation(): the ONE rule, used by the conversations
--    policies. messages and message_reactions need no change: their
--    policies check `EXISTS (SELECT … FROM conversations …)`, and Postgres
--    applies the conversations policy inside that subquery, so a chat an
--    agent cannot see has messages they cannot see either.
--    apps/api mirrors the rule in TypeScript (conversation-access.util.ts)
--    for the routes that run through Prisma, which bypasses RLS.
-- 5. A trigger pins a conversation's / member's department to the same
--    workspace — the FK alone would accept another tenant's department id.
--
-- Idempotent.
-- ============================================================

CREATE TABLE IF NOT EXISTS public.departments (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id  UUID NOT NULL REFERENCES public.accounts (id) ON DELETE CASCADE,
  name        TEXT NOT NULL,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
  CONSTRAINT departments_name_len CHECK (char_length(btrim(name)) BETWEEN 1 AND 60)
);
CREATE UNIQUE INDEX IF NOT EXISTS departments_account_name_key
  ON public.departments (account_id, lower(btrim(name)));

ALTER TABLE public.departments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS departments_select ON public.departments;
CREATE POLICY departments_select ON public.departments
  FOR SELECT USING (is_account_member(account_id));
DROP POLICY IF EXISTS departments_modify ON public.departments;
CREATE POLICY departments_modify ON public.departments
  FOR ALL USING (is_account_member(account_id, 'admin'))
  WITH CHECK (is_account_member(account_id, 'admin'));

ALTER TABLE public.account_members
  ADD COLUMN IF NOT EXISTS department_id UUID
    REFERENCES public.departments (id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS inbox_scope TEXT NOT NULL DEFAULT 'all';
ALTER TABLE public.account_members DROP CONSTRAINT IF EXISTS account_members_inbox_scope_check;
ALTER TABLE public.account_members
  ADD CONSTRAINT account_members_inbox_scope_check
  CHECK (inbox_scope IN ('all', 'department', 'assigned'));

ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS department_id UUID
    REFERENCES public.departments (id) ON DELETE SET NULL;
CREATE INDEX IF NOT EXISTS idx_conversations_department
  ON public.conversations (account_id, department_id)
  WHERE department_id IS NOT NULL;

-- 5. Same-workspace pin ------------------------------------------------------
CREATE OR REPLACE FUNCTION public.department_same_account()
RETURNS TRIGGER
LANGUAGE plpgsql
SET search_path = public
AS $$
BEGIN
  IF NEW.department_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM departments d
    WHERE d.id = NEW.department_id AND d.account_id = NEW.account_id
  ) THEN
    RAISE EXCEPTION 'department belongs to another workspace'
      USING ERRCODE = 'check_violation';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS conversations_department_same_account ON public.conversations;
CREATE TRIGGER conversations_department_same_account
  BEFORE INSERT OR UPDATE OF department_id ON public.conversations
  FOR EACH ROW EXECUTE FUNCTION public.department_same_account();

DROP TRIGGER IF EXISTS account_members_department_same_account ON public.account_members;
CREATE TRIGGER account_members_department_same_account
  BEFORE INSERT OR UPDATE OF department_id ON public.account_members
  FOR EACH ROW EXECUTE FUNCTION public.department_same_account();

-- 4. The rule ---------------------------------------------------------------
-- SECURITY DEFINER for the same reason as is_account_member(): it reads
-- account_members, whose own policies would otherwise recurse. It answers
-- only about auth.uid(), so it reveals nothing about anybody else.
CREATE OR REPLACE FUNCTION public.can_see_conversation(
  p_account_id     UUID,
  p_department_id  UUID,
  p_assigned_to    UUID
)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM account_members m
    WHERE m.user_id = auth.uid()
      AND m.account_id = p_account_id
      AND m.suspended_at IS NULL
      AND (
        m.role IN ('owner', 'admin')
        OR m.inbox_scope = 'all'
        OR p_assigned_to = auth.uid()
        OR (
          m.inbox_scope = 'department'
          AND (p_department_id IS NULL OR p_department_id = m.department_id)
        )
      )
  );
$$;
REVOKE ALL ON FUNCTION public.can_see_conversation(UUID, UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_see_conversation(UUID, UUID, UUID) TO authenticated;

DROP POLICY IF EXISTS conversations_select ON public.conversations;
CREATE POLICY conversations_select ON public.conversations
  FOR SELECT USING (
    can_see_conversation(account_id, department_id, assigned_agent_id)
  );

-- Writing requires agent+ AND being able to see the chat AS IT IS, so a
-- scoped agent cannot reach a hidden chat to reassign it to themselves.
-- WITH CHECK is explicit and deliberately looser: the chat AFTER the write
-- only has to stay in the workspace, which is what lets an agent transfer
-- a chat to another department or teammate (it then leaves their view).
-- Without it, WITH CHECK would default to USING and refuse exactly that.
DROP POLICY IF EXISTS conversations_update ON public.conversations;
CREATE POLICY conversations_update ON public.conversations
  FOR UPDATE USING (
    is_account_member(account_id, 'agent')
    AND can_see_conversation(account_id, department_id, assigned_agent_id)
  )
  WITH CHECK (is_account_member(account_id, 'agent'));

DROP POLICY IF EXISTS conversations_delete ON public.conversations;
CREATE POLICY conversations_delete ON public.conversations
  FOR DELETE USING (
    is_account_member(account_id, 'agent')
    AND can_see_conversation(account_id, department_id, assigned_agent_id)
  );
