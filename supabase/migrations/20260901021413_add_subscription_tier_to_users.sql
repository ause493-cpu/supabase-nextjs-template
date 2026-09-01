-- Add subscription_tier to public.users
--
-- Notion task: "Feature: Add Subscription Tier" (Engineering_Sprint_Board)
--   https://app.notion.com/p/Feature-Add-Subscription-Tier-396d473a25a480389bd9f4a1a2cfcdcc
-- Product context: "Subscription Tier V2 PRD"
--   https://app.notion.com/p/Subscription-Tier-V2-PRD-3b1d473a25a480e98efbfff7dcc62fd8
--
-- Spec, verbatim from the sprint card:
--   column name : subscription_tier
--   data type   : VARCHAR(50)
--   default     : 'free'
--   constraint  : NOT NULL
--
-- Target table is public.users. auth.users is Supabase-managed and is
-- deliberately left untouched.
--
-- ---------------------------------------------------------------------------
-- Why this does not lock the table for any meaningful duration
-- ---------------------------------------------------------------------------
-- PostgreSQL 11+ stores a non-volatile column default in the catalog
-- (pg_attribute.attmissingval) rather than rewriting the heap. Existing rows
-- are never touched; the default is materialised on read. The target server is
-- PostgreSQL 17.6, so ADD COLUMN ... NOT NULL DEFAULT 'free' is O(1) in table
-- size -- no rewrite, no backfill, no long-held lock.
--
-- The statement does still take a brief ACCESS EXCLUSIVE lock on public.users.
-- The real production risk is not the duration of our own work but queueing:
-- if a long-running query holds a conflicting lock, our ALTER waits, and every
-- subsequent reader queues behind us. lock_timeout makes us fail fast and
-- release instead of causing that pile-up. A failed migration here is safe to
-- retry; a lock convoy is not.
--
-- Backwards compatibility: no UPDATE is issued. Every pre-existing row resolves
-- to 'free' via the stored default, so current free-tier users keep working
-- with no data movement and no application change required. Readers that do not
-- know about the column are unaffected; writers that omit it get 'free'.
-- ---------------------------------------------------------------------------

BEGIN;

-- Fail fast rather than queueing behind a long transaction and blocking readers.
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

ALTER TABLE public.users
    ADD COLUMN IF NOT EXISTS subscription_tier VARCHAR(50) NOT NULL DEFAULT 'free';

COMMENT ON COLUMN public.users.subscription_tier IS
    'Billing tier for the user. NOT NULL, defaults to ''free''. Added for Subscription Tier V2.';

COMMIT;

-- ---------------------------------------------------------------------------
-- Rollback (see PR description):
--
--   BEGIN;
--   SET LOCAL lock_timeout = '3s';
--   ALTER TABLE public.users DROP COLUMN IF EXISTS subscription_tier;
--   COMMIT;
--
-- DROP COLUMN is also catalog-only and does not rewrite the table.
-- ---------------------------------------------------------------------------
