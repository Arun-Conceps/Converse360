-- ============================================================
-- 116 — Conversation priority (C2.0 handoff A01)
--
-- An agent can mark a thread low / normal / high / urgent so the inbox
-- puts the urgent ones first. NOT NULL with a default, so every existing
-- row reads 'normal' and no consumer has to handle NULL.
--
-- Written from the browser/app under the existing conversations UPDATE
-- policy (members of the workspace), exactly like status and assignment.
-- Idempotent.
-- ============================================================

ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS priority TEXT NOT NULL DEFAULT 'normal';

ALTER TABLE public.conversations DROP CONSTRAINT IF EXISTS conversations_priority_check;
ALTER TABLE public.conversations
  ADD CONSTRAINT conversations_priority_check
  CHECK (priority IN ('low', 'normal', 'high', 'urgent'));

-- The inbox filter "high and urgent only" per workspace.
CREATE INDEX IF NOT EXISTS idx_conversations_priority
  ON public.conversations (account_id, priority)
  WHERE priority IN ('high', 'urgent');
