-- Subscription Tier V2: additive expansion of the existing public.users table.
-- Task: https://www.notion.so/396d473a25a480389bd9f4a1a2cfcdcc
-- Contract: VARCHAR(50), NOT NULL, DEFAULT 'free'. No paid-user backfill.
-- Requires the existing users baseline and the standard Supabase API roles.
-- See ../tests/subscription_tier/README.md for validation and rollback gates.

BEGIN;

SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '5s';
SET LOCAL idle_in_transaction_session_timeout = '5s';

-- PostgreSQL 11+ stores a constant ADD COLUMN default in metadata. Keeping the
-- non-null default and NOT NULL in this one ADD avoids rewriting/backfilling
-- existing rows and avoids a separate SET NOT NULL validation scan.
DO $preflight$
BEGIN
    IF current_setting('server_version_num')::integer < 110000 THEN
        RAISE EXCEPTION 'subscription_tier requires PostgreSQL 11 or newer';
    END IF;
END;
$preflight$;

-- ALTER TABLE cannot be lock-free. Fail immediately if any transaction is
-- using users, rather than queueing ACCESS EXCLUSIVE ahead of application
-- reads/writes. Retry the entire migration after the blocker has finished.
LOCK TABLE public.users IN ACCESS EXCLUSIVE MODE NOWAIT;

ALTER TABLE public.users
    ADD COLUMN subscription_tier VARCHAR(50) NOT NULL DEFAULT 'free';

-- Live inspection found table-wide INSERT/UPDATE for both client roles.
-- A column-level REVOKE alone cannot override a table-level GRANT. Replace
-- those two grants with the four existing writable columns, atomically with
-- ADD COLUMN. Legacy inserts/updates retain access; the new tier is server-only.
-- Existing SELECT, DELETE, RLS, other privileges and backend grants are unchanged.
REVOKE INSERT, UPDATE ON TABLE public.users FROM PUBLIC, anon, authenticated;
GRANT INSERT (id, email, name, created_at),
      UPDATE (id, email, name, created_at)
    ON TABLE public.users TO anon, authenticated;

-- Fail closed if inherited privileges differ from the inspected deployment.
DO $permissions$
BEGIN
    IF has_column_privilege('anon', 'public.users', 'subscription_tier', 'INSERT')
       OR has_column_privilege('anon', 'public.users', 'subscription_tier', 'UPDATE')
       OR has_column_privilege('authenticated', 'public.users', 'subscription_tier', 'INSERT')
       OR has_column_privilege('authenticated', 'public.users', 'subscription_tier', 'UPDATE') THEN
        RAISE EXCEPTION 'Untrusted API roles can write subscription_tier; review inherited grants';
    END IF;
END;
$permissions$;

COMMIT;
