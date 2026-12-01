-- ============================================================
-- whatsapp_config.catalog_id (QA BUG-003 root cause).
--
-- schema.prisma declares whatsapp_config.catalog_id, but no migration ever
-- created it. A database built from these migrations therefore lacks the
-- column, and every Prisma read of whatsapp_config that selects it fails with
-- "The column `whatsapp_config.catalog_id` does not exist" -- which GET
-- /whatsapp/config surfaced as reason = config_unavailable on every dashboard
-- page load.
--
-- Additive and idempotent: a database that already has the column is a no-op.
-- ============================================================

ALTER TABLE public.whatsapp_config
  ADD COLUMN IF NOT EXISTS catalog_id TEXT;
