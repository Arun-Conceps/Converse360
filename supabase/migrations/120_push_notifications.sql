-- 120: push notifications for the mobile app (FCM).
--
-- TWO TABLES.
--
--   device_tokens  one row per installed app that said "send me pushes".
--                  Keyed by the FCM token itself: a token names one app
--                  install, so registering it again (new sign-in, new
--                  workspace) MOVES it rather than duplicating it.
--                  A token is bound to ONE workspace — the one the phone
--                  has open. Switching workspace re-registers it, so a push
--                  for client A never lands on a phone looking at client B.
--
--   push_outbox    work list for the API's push sweep. Fed by triggers, so
--                  every writer is covered without each one knowing about
--                  push: the assignment trigger (027), note @mentions (100),
--                  the notify_team automation step (091), campaign approvals
--                  (115), and inbound customer messages on every channel.
--
-- WHY AN OUTBOX AND NOT AN API HOOK: half of what deserves a push is
-- written by SQL triggers fired from the BROWSER (assignment, mentions),
-- which apps/api never sees. The outbox is the one place they all meet.
--
-- ⚠️ Staging shares this database with production. Only the server with
-- PUSH_ENABLED=true runs the sweep; the other must not, or it claims rows
-- (with staging's credentials) and production never sends them.
--
-- Both tables are API-only: RLS on, ZERO policies, rights revoked —
-- a device token is a delivery address for somebody's lock screen.

CREATE TABLE IF NOT EXISTS public.device_tokens (
  token        text PRIMARY KEY CHECK (length(token) BETWEEN 20 AND 4096),
  user_id      uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  account_id   uuid NOT NULL REFERENCES public.accounts(id) ON DELETE CASCADE,
  platform     text NOT NULL CHECK (platform IN ('android', 'ios')),
  app_version  text,
  created_at   timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_device_tokens_account_user
  ON public.device_tokens (account_id, user_id);

ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.device_tokens FROM anon, authenticated;

-- No foreign keys on purpose: the row only points at what to send, and the
-- sweep tolerates the referenced row having gone (it just skips it).
CREATE TABLE IF NOT EXISTS public.push_outbox (
  id         bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  kind       text NOT NULL CHECK (kind IN ('notification', 'message')),
  account_id uuid NOT NULL,
  ref_id     uuid NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_push_outbox_created
  ON public.push_outbox (created_at);

ALTER TABLE public.push_outbox ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.push_outbox FROM anon, authenticated;

-- ------------------------------------------------------------------
-- Feeders. Both are cheap no-ops for a workspace where nobody has the
-- app (one indexed EXISTS), so the outbox cannot grow for workspaces that
-- will never drain it. Both swallow their own errors: a push is never
-- worth failing the message or the assignment that caused it.
-- ------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.push_outbox_from_notification()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM device_tokens
    WHERE account_id = NEW.account_id AND user_id = NEW.user_id
  ) THEN
    INSERT INTO push_outbox (kind, account_id, ref_id)
    VALUES ('notification', NEW.account_id, NEW.id);
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'push_outbox_from_notification(%): %', NEW.id, SQLERRM;
  RETURN NEW;
END;
$$;

ALTER FUNCTION public.push_outbox_from_notification() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.push_outbox_from_notification() FROM PUBLIC;

DROP TRIGGER IF EXISTS on_notification_push ON public.notifications;
CREATE TRIGGER on_notification_push
  AFTER INSERT ON public.notifications
  FOR EACH ROW EXECUTE FUNCTION public.push_outbox_from_notification();

CREATE OR REPLACE FUNCTION public.push_outbox_from_message()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_account uuid;
BEGIN
  SELECT account_id INTO v_account
  FROM conversations WHERE id = NEW.conversation_id;

  IF v_account IS NOT NULL AND EXISTS (
    SELECT 1 FROM device_tokens WHERE account_id = v_account
  ) THEN
    INSERT INTO push_outbox (kind, account_id, ref_id)
    VALUES ('message', v_account, NEW.id);
  END IF;
  RETURN NEW;
EXCEPTION WHEN OTHERS THEN
  RAISE WARNING 'push_outbox_from_message(%): %', NEW.id, SQLERRM;
  RETURN NEW;
END;
$$;

ALTER FUNCTION public.push_outbox_from_message() OWNER TO postgres;
REVOKE ALL ON FUNCTION public.push_outbox_from_message() FROM PUBLIC;

-- Customer messages only: an agent's or the bot's own reply is not news.
DROP TRIGGER IF EXISTS on_customer_message_push ON public.messages;
CREATE TRIGGER on_customer_message_push
  AFTER INSERT ON public.messages
  FOR EACH ROW
  WHEN (NEW.sender_type = 'customer')
  EXECUTE FUNCTION public.push_outbox_from_message();
