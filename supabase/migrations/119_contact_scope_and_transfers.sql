-- ============================================================
-- 119 — Inbox scope reaches contacts; transfers out of view work
--       (mobile QA cycle 2: C2-01, C2-07)
--
-- C2-01 (High). Migration 117 scoped CONVERSATIONS to a member's inbox
-- scope, but contacts and contact_notes kept 017's "any member" policies.
-- So an agent restricted to Sales could not open Tara's Support chat, yet
-- opened Tara from the Contacts tab and read her phone, her email and the
-- team's internal notes written in that chat. The scope was a filter on
-- one screen, not a rule.
--
-- can_see_contact() is the rule, and it is DERIVED from conversations so
-- there is one source of truth: a member sees a contact when
--   * they are owner/admin, or their inbox_scope is 'all' (unchanged for
--     everyone until an admin restricts them), or
--   * they created it (contacts.user_id) — otherwise a scoped agent's own
--     INSERT … RETURNING would fail on the row they just wrote, or
--   * they can see at least one of its conversations, or
--   * their scope is 'department' and the contact has NO conversation at
--     all — the contact-level twin of the shared queue: nobody has routed
--     it anywhere yet, and hiding it from everybody but admins would make
--     an imported lead unworkable.
-- A contact whose only chat sits in another department is therefore
-- hidden, with its notes.
--
-- contact_notes follow their contact: a note is about a person, and the
-- person is what the scope protects.
--
-- C2-07. 117's conversations_update gave WITH CHECK a looser expression so
-- an agent could transfer a chat out of their own view. That never worked:
-- when an UPDATE needs read access (any WHERE clause naming a column, which
-- is every PostgREST update), Postgres also applies the SELECT policy to the
-- NEW row. The moved chat is invisible to its mover, so the update fails —
-- "Could not move the conversation" on the phone, and the same for a scoped
-- agent reassigning a chat to a teammate. The transfer is therefore an RPC
-- that authorises against the chat AS IT IS and then writes.
--
-- Idempotent.
-- ============================================================

-- 1. The contact rule ---------------------------------------------------------
-- SECURITY DEFINER for the same reason as can_see_conversation(): it reads
-- account_members and conversations, whose own policies would recurse or
-- hide the very rows it is asking about. It answers only for auth.uid().
CREATE OR REPLACE FUNCTION public.can_see_contact(
  p_account_id  UUID,
  p_contact_id  UUID,
  p_created_by  UUID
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
        OR p_created_by = auth.uid()
        OR EXISTS (
          SELECT 1 FROM conversations c
          WHERE c.account_id = p_account_id
            AND c.contact_id = p_contact_id
            AND (
              c.assigned_agent_id = auth.uid()
              OR (
                m.inbox_scope = 'department'
                AND (c.department_id IS NULL OR c.department_id = m.department_id)
              )
            )
        )
        OR (
          m.inbox_scope = 'department'
          AND NOT EXISTS (
            SELECT 1 FROM conversations c
            WHERE c.account_id = p_account_id AND c.contact_id = p_contact_id
          )
        )
      )
  );
$$;
REVOKE ALL ON FUNCTION public.can_see_contact(UUID, UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_see_contact(UUID, UUID, UUID) TO authenticated;

-- For tables that carry only a contact id (contact_notes).
CREATE OR REPLACE FUNCTION public.can_see_contact_id(p_contact_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(
    (SELECT can_see_contact(c.account_id, c.id, c.user_id)
     FROM contacts c WHERE c.id = p_contact_id),
    false
  );
$$;
REVOKE ALL ON FUNCTION public.can_see_contact_id(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.can_see_contact_id(UUID) TO authenticated;

-- 2. contacts ------------------------------------------------------------------
-- INSERT is unchanged (agent+): creating a contact reveals nothing.
DROP POLICY IF EXISTS contacts_select ON public.contacts;
CREATE POLICY contacts_select ON public.contacts
  FOR SELECT USING (can_see_contact(account_id, id, user_id));

DROP POLICY IF EXISTS contacts_update ON public.contacts;
CREATE POLICY contacts_update ON public.contacts
  FOR UPDATE USING (
    is_account_member(account_id, 'agent')
    AND can_see_contact(account_id, id, user_id)
  );

DROP POLICY IF EXISTS contacts_delete ON public.contacts;
CREATE POLICY contacts_delete ON public.contacts
  FOR DELETE USING (
    is_account_member(account_id, 'agent')
    AND can_see_contact(account_id, id, user_id)
  );

-- 3. contact_notes ---------------------------------------------------------------
DROP POLICY IF EXISTS contact_notes_select ON public.contact_notes;
CREATE POLICY contact_notes_select ON public.contact_notes
  FOR SELECT USING (
    is_account_member(account_id) AND can_see_contact_id(contact_id)
  );

DROP POLICY IF EXISTS contact_notes_insert ON public.contact_notes;
CREATE POLICY contact_notes_insert ON public.contact_notes
  FOR INSERT WITH CHECK (
    is_account_member(account_id, 'agent') AND can_see_contact_id(contact_id)
  );

DROP POLICY IF EXISTS contact_notes_update ON public.contact_notes;
CREATE POLICY contact_notes_update ON public.contact_notes
  FOR UPDATE USING (
    is_account_member(account_id, 'agent') AND can_see_contact_id(contact_id)
  );

DROP POLICY IF EXISTS contact_notes_delete ON public.contact_notes;
CREATE POLICY contact_notes_delete ON public.contact_notes
  FOR DELETE USING (
    is_account_member(account_id, 'agent') AND can_see_contact_id(contact_id)
  );

-- 4. Transfers ---------------------------------------------------------------------
-- SECURITY DEFINER and granted to authenticated, so the authorisation is
-- all here: the caller must be an unsuspended agent+ of the chat's
-- workspace who can see the chat AS IT IS NOW. The destination needs no
-- visibility check — moving a chat out of your view is the point. The
-- department_same_account trigger still refuses another tenant's
-- department, and on_conversation_assigned still notifies the assignee.
CREATE OR REPLACE FUNCTION public.transfer_conversation(
  p_conversation_id  UUID,
  p_set_department   BOOLEAN DEFAULT false,
  p_department_id    UUID    DEFAULT NULL,
  p_set_assignee     BOOLEAN DEFAULT false,
  p_assignee_id      UUID    DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_conv conversations%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Unauthorized' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_conv FROM conversations WHERE id = p_conversation_id;
  IF NOT FOUND
     OR NOT is_account_member(v_conv.account_id, 'agent')
     OR NOT can_see_conversation(v_conv.account_id, v_conv.department_id, v_conv.assigned_agent_id)
  THEN
    -- Same answer for "missing" and "not yours", so ids cannot be probed.
    RAISE EXCEPTION 'Conversation not found' USING ERRCODE = 'P0002';
  END IF;

  IF p_set_assignee AND p_assignee_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM account_members m
    WHERE m.account_id = v_conv.account_id
      AND m.user_id = p_assignee_id
      AND m.suspended_at IS NULL
  ) THEN
    RAISE EXCEPTION 'Assignee is not a member of this workspace'
      USING ERRCODE = 'check_violation';
  END IF;

  UPDATE conversations SET
    department_id     = CASE WHEN p_set_department THEN p_department_id ELSE department_id END,
    assigned_agent_id = CASE WHEN p_set_assignee  THEN p_assignee_id  ELSE assigned_agent_id END
  WHERE id = p_conversation_id;
END;
$$;
REVOKE ALL ON FUNCTION public.transfer_conversation(UUID, BOOLEAN, UUID, BOOLEAN, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.transfer_conversation(UUID, BOOLEAN, UUID, BOOLEAN, UUID) TO authenticated;

COMMENT ON FUNCTION public.transfer_conversation(UUID, BOOLEAN, UUID, BOOLEAN, UUID) IS
  'Move a chat to a department and/or teammate. Authorised against the chat as it is now; '
  'a plain UPDATE cannot move a chat out of the caller''s own view (the SELECT policy '
  'applies to the new row). See migration 119.';
