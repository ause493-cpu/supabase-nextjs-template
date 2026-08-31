-- Migration: add subscription_tier to public.users
-- Task: "Feature: Add Subscription Tier" - Engineering_Sprint_Board (Notion)
--   https://app.notion.com/p/Feature-Add-Subscription-Tier-396d473a25a480389bd9f4a1a2cfcdcc
-- PRD:  "Subscription Tier V2 PRD" (Notion)
--
-- Constraints (from the Notion card):
--   * Column name: subscription_tier
--   * Data type:   VARCHAR(50)
--   * Default:     'free'
--   * Constraint:  NOT NULL
--
-- Lock-safety (Postgres 17):
--   * ADD COLUMN with a constant DEFAULT is metadata-only since PG 11
--     ("fast default"): no table rewrite; existing rows resolve to 'free'.
--   * NOT NULL in the same statement needs no full-table scan because the
--     fast default guarantees every row a value.
--   * The brief ACCESS EXCLUSIVE lock is guarded by lock_timeout so the DDL
--     fails fast instead of queueing behind long transactions and blocking
--     reads/writes on public.users. Safe to retry on timeout.

SET lock_timeout = '5s';
SET statement_timeout = '30s';

ALTER TABLE public.users
  ADD COLUMN IF NOT EXISTS subscription_tier VARCHAR(50) NOT NULL DEFAULT 'free';

COMMENT ON COLUMN public.users.subscription_tier IS
  'Billing tier (e.g. free, pro). Existing users default to free per Subscription Tier V2 PRD.';

RESET lock_timeout;
RESET statement_timeout;
