-- Source: https://app.notion.com/p/396d473a25a480389bd9f4a1a2cfcdcc
-- Adds only public.users.subscription_tier; auth.users is deliberately untouched.
-- PostgreSQL 11+ uses a constant missing-value default for existing rows, avoiding
-- a heap rewrite or UPDATE backfill. Legacy inserts that omit the field get free.
-- This is NOT lock-free: a brief ACCESS EXCLUSIVE lock is unavoidable.
-- NOWAIT refuses to queue behind active readers/writers. Retry the whole migration
-- later with backoff on SQLSTATE 55P03; do not increase timeouts or kill sessions.
-- Run as a standalone migration with stop-on-error, not inside a larger transaction.

BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '5s';
SET LOCAL idle_in_transaction_session_timeout = '5s';

DO $preflight$
BEGIN
    IF current_setting('server_version_num')::integer < 110000 THEN
        RAISE EXCEPTION 'subscription_tier requires PostgreSQL 11+ for a rewrite-free constant default';
    END IF;
    IF to_regclass('public.users') IS NULL THEN
        RAISE EXCEPTION 'public.users is missing; reconcile the existing schema baseline before applying this migration';
    END IF;
END;
$preflight$;

LOCK TABLE public.users IN ACCESS EXCLUSIVE MODE NOWAIT;
ALTER TABLE public.users
    ADD COLUMN subscription_tier VARCHAR(50) NOT NULL DEFAULT 'free';
COMMIT;

-- Do not use IF NOT EXISTS: an unexpected existing column must fail for DBA review,
-- rather than silently accepting a wrong type, missing default, or nullable column.
-- No tier enum, pricing column, index, RLS change, or paid-user backfill is implied
-- by the source card. In particular, do not infer a paid plan from subscriptions.
-- Preferred rollback: stop new tier-dependent code/writers and roll back the app,
-- retaining this additive column and all tier values. A destructive DROP COLUMN
-- requires a verified backup, dependency review, and DBA approval (see PR runbook).
