-- ============================================================
-- Resync broadcasts.total_recipients with the recipient rows (QA NEW-01).
--
-- Retest showed "Total recipients 9" over a list of 8 rows. total_recipients is
-- written once, at acceptance, and nothing re-derives it, so any later removal
-- of a broadcast_recipients row (a row deleted by hand/bulk surgery, a removed
-- contact in an older database where the FK still cascades) leaves the headline
-- number ahead of the list. Migration 108 already treats broadcast_recipients as
-- the truth for every other counter; this makes total_recipients follow suit.
--
-- Two changes:
--   1. recompute_broadcast_counts() now also refreshes total_recipients — but
--      only when the broadcast has at least one row, so a broadcast whose rows
--      are gone entirely is not silently rewritten to 0.
--   2. One-off pass over every broadcast that has rows and has left draft.
--
-- Idempotent: recomputing from the rows is a no-op on healthy broadcasts.
-- ============================================================

CREATE OR REPLACE FUNCTION public.recompute_broadcast_counts(bid UUID)
RETURNS VOID AS $$
BEGIN
  UPDATE broadcasts b SET
    total_recipients = agg.total_recipients,
    sent_count       = agg.sent_count,
    delivered_count  = agg.delivered_count,
    read_count       = agg.read_count,
    replied_count    = agg.replied_count,
    failed_count     = agg.failed_count,
    updated_at       = NOW()
  FROM (
    SELECT
      COUNT(*)                                                                 AS total_recipients,
      COUNT(*) FILTER (WHERE status IN ('sent','delivered','read','replied')) AS sent_count,
      COUNT(*) FILTER (WHERE status IN ('delivered','read','replied'))        AS delivered_count,
      COUNT(*) FILTER (WHERE status IN ('read','replied'))                    AS read_count,
      COUNT(*) FILTER (WHERE status = 'replied')                              AS replied_count,
      COUNT(*) FILTER (WHERE status = 'failed')                               AS failed_count
    FROM broadcast_recipients
    WHERE broadcast_id = bid
    HAVING COUNT(*) > 0
  ) agg
  WHERE b.id = bid;
END;
$$ LANGUAGE plpgsql SECURITY DEFINER SET search_path = public;

DO $$
DECLARE
  b RECORD;
BEGIN
  FOR b IN
    SELECT br.id
    FROM public.broadcasts br
    WHERE br.status <> 'draft'
      AND br.total_recipients IS DISTINCT FROM
          (SELECT COUNT(*) FROM public.broadcast_recipients r WHERE r.broadcast_id = br.id)
      AND EXISTS (SELECT 1 FROM public.broadcast_recipients r WHERE r.broadcast_id = br.id)
  LOOP
    PERFORM public.recompute_broadcast_counts(b.id);
  END LOOP;
END $$;
