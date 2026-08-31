# Subscription tier migration: validation and rollout

## Source requirements and scope

- [Subscription Tier V2 PRD](https://www.notion.so/3b1d473a25a480e98efbfff7dcc62fd8): enable billing, preserve a seamless transition for existing users; Pro is $29/month.
- [Feature: Add Subscription Tier](https://www.notion.so/396d473a25a480389bd9f4a1a2cfcdcc) in **Engineering_Sprint_Board**: alter `users` with `subscription_tier VARCHAR(50) NOT NULL DEFAULT 'free'`.

Only that sprint card supplied engineering requirements. There were no unresolved comments or additional rollback instructions on it. The rollback procedure below is derived from the free-default/backwards-compatibility requirements; it is not a quoted Notion mandate. Pricing belongs in billing configuration, not a users-table default. Neither source defines an exhaustive tier allowlist, so this migration does not invent an enum or CHECK constraint.

## Inspected database

Read-only inspection on 2026-08-31 found PostgreSQL **17.6**, two `public.users` rows and no `public.subscriptions` rows. No user records were exported.

| Existing `public.users` column | Definition |
| --- | --- |
| `id` | UUID primary key, default `gen_random_uuid()` |
| `email` | VARCHAR(255), NOT NULL, UNIQUE |
| `name` | VARCHAR(100), nullable |
| `created_at` | TIMESTAMPTZ, nullable, default CURRENT_TIMESTAMP |

There are no user-table foreign keys, user triggers, inheritance children, or RLS policies. `users_pkey` and `users_email_key` are the existing indexes. `public.users` is distinct from Supabase-managed `auth.users`; do not alter `auth.users` or assume the two IDs are linked.

`public.subscriptions(id, user_id, plan_name, active)` is separate; its `user_id` has no declared FK to `public.users`. `public.payments.subscription_id` references `public.subscriptions.id`. This change does not rewrite those tables or infer paid entitlements from them.

## Design and compatibility

The single ADD COLUMN uses PostgreSQL's constant-default metadata path. Existing tuples read as `free` without UPDATE/backfill; new inserts omitting the column receive `free`. Explicit NULL is rejected, as requested. All four legacy column definitions and values remain unchanged. No index is needed for the stated requirements.

Live `anon` and `authenticated` roles have table-wide INSERT/UPDATE. Without adjustment, those grants would allow self-assignment of `pro`. The migration atomically replaces those two grants with INSERT/UPDATE grants on the four existing columns only. Legacy named-column inserts, updates and upserts continue to work; client payloads must omit `subscription_tier`. Privileged backend writes through `service_role` remain possible. Inherited privileges that still permit client tier writes abort the entire migration.

This is **not a general RLS remediation**: pre-existing SELECT/DELETE/TRUNCATE/TRIGGER privileges and disabled RLS remain. Enabling RLS without an approved ownership model could break legacy users, and public users IDs are not proven to be auth IDs. Before deployment, a DBA must define and test appropriate RLS and least-privilege access, including deletion/recreation behavior. See the [Supabase RLS-disabled advisor](https://supabase.com/docs/guides/database/database-linter?lint=0013_rls_disabled_in_public).

## Downtime risk and deployment gates

Expected disruption is low after staging validation, but **zero locking/downtime is not guaranteed**. ADD COLUMN and grant changes need a brief ACCESS EXCLUSIVE lock. NOWAIT prevents the migration from queueing behind a long-running reader/writer and delaying later application queries. If the lock is unavailable, SQLSTATE `55P03` aborts the migration with no column/grant changes. Retry the whole migration with bounded external backoff in a quieter period; do not spin or terminate application transactions automatically.

The migration sets a 1-second lock timeout, 5-second statement timeout, and 5-second idle-in-transaction timeout. Timeouts are per statement/idle interval, not a guaranteed upper bound on total transaction duration. Application requests may briefly block while the lock is held. There is no table rewrite, backfill, validation scan, index build, or data operation in the migration. Do not add backfills or slow work to this transaction.

Before merging/deploying:

1. Resolve **schema drift**. The current repository migrations do not create `public.users`, while the live database does. A clean full replay will fail without an approved baseline. This migration deliberately errors on a missing table rather than silently skipping it or inventing production bootstrap DDL. Capture/reconcile the real baseline in a separately reviewed change, including migration history, then test a full reset in staging.
2. Reconcile database versions: the existing `supabase/config.toml` specifies PostgreSQL 15, while live is 17.6. The SQL fast-default technique supports 11+, but these tests ran on 17.6, not a full Supabase 15 stack. Update local/staging configuration through the team's normal review process.
3. Resolve the existing RLS/access-control findings; validate real signup, profile, upsert, and server-side billing paths. Check cached SELECT-star prepared statements and schema-cache reload behavior.
4. Verify a recent recoverable backup; inspect current grants, dependencies, active/long-running transactions and deployment privileges. Run the migration and tests in staging, then schedule a low-traffic rollout with a DBA available. Monitor errors, blocked queries and replication lag.
5. Keep paid-tier writers and entitlement activation disabled until validation succeeds. Grant changes protect direct client writes to the new column but are not a replacement for the billing authorization design.

No workflow files currently exist in this repository. `validate-db.yml` in the supplied API example is a user-approved placeholder, not a created or executable pipeline. No production migration or workflow dispatch was performed.

## Reproducible SQL contract tests

Use a **disposable PostgreSQL 17 database whose name starts with `subscription_tier_test`**. Do not run the fixture on staging/production data. It refuses a different database name and fails if users already exists. It contains only synthetic data. Run as the test database owner with permission to create the three test roles if absent.

From the repository root, with psql available and `TEST_DATABASE_URL` pointing only to the disposable database:

```sh
psql "$TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -f supabase/tests/subscription_tier/baseline.sql
psql "$TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -f supabase/migrations/20260831115828_add_users_subscription_tier.sql
psql "$TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 -f supabase/tests/subscription_tier/checks.sql
```

`checks.sql` rolls back all its writes. Coverage: legacy free users; VARCHAR(50)/NOT NULL; defaulted legacy inserts; old-column updates/upserts; NULL and 51-character rejection; 50-character acceptance; client INSERT/UPDATE tier denial; privileged backend INSERT/UPDATE tier success.

Additional local PostgreSQL 17.6 tests passed with **100,002 synthetic rows**: unchanged relation file and tuple identities; metadata missing-value `free`; immediate lock-contention failure with reads still available; atomic rollback after an injected late failure; inherited-grant rejection; duplicate-column drift failure; released locks/restored timeouts; dependency-safe and contended rollback; old-row/grant preservation; reapplication. These isolated-engine tests do not substitute for production-scale or full Supabase/PostgREST testing.

Supabase CLI **2.83.0** also passed direct loopback `migration up` contention/retry, SQL checks, history inspection, and tracked rerun. The filename was generated by `supabase migration new add_users_subscription_tier`. The newer 2.116.0 launcher required writing to an unavailable home directory, so the checksum-verified 2.83.0 release was used for these local tests; no CLI/runtime dependencies were added to the application.

To reproduce contention, hold `BEGIN; SELECT 1 FROM public.users LIMIT 1;` in one test connection, run the migration in another, expect `55P03`, then ROLLBACK the holder and retry. Use `ON_ERROR_STOP`; after any error, disconnect or ROLLBACK before retrying.

## Rollback derived from the Notion requirements

**Before commit / failed migration:** PostgreSQL rolls back the new column and ACL changes together. Confirm migration history and retry only after the blocker is gone. If connectivity fails around commit, inspect both the schema and `supabase_migrations.schema_migrations` before retrying; do not blindly repair history.

**Preferred after deployment:** disable subscription writes/activation, roll back the application to its previous version, and **retain the additive column, NOT NULL, `free` default and restricted tier grants**. Existing users and old-column writes continue working; no billing metadata is destroyed. Reverting a Git commit does not revert an applied database migration.

**Optional full schema reversal, only with DBA approval:** stop all tier writers and dependent application versions first. Export/verify `id, subscription_tier` to an approved private backup location and record the current ACLs. Before taking the DDL lock, check for non-free rows and inventory dependent views/functions/policies. If any non-free tier has been written, do not drop the column as an incident response: keep it and use the application-only rollback until billing reconciliation and archival are approved. Never mass-reset paid users to `free`.

If this is a confirmed pre-billing rollback, dependencies have been removed explicitly, and the observed four-column ACL baseline still applies, create a **new, separately reviewed forward migration** containing:

```sql
BEGIN;
SET LOCAL lock_timeout = '1s';
SET LOCAL statement_timeout = '5s';
SET LOCAL idle_in_transaction_session_timeout = '5s';
LOCK TABLE public.users IN ACCESS EXCLUSIVE MODE NOWAIT;
ALTER TABLE public.users DROP COLUMN subscription_tier RESTRICT;
GRANT INSERT, UPDATE ON TABLE public.users TO anon, authenticated;
COMMIT;
```

This removes only the new column and restores the inspected legacy table-wide INSERT/UPDATE grants; it does not drop users or touch subscriptions/payments. RESTRICT fails on dependencies; never add CASCADE. The drop still needs a brief exclusive lock and permanently removes tier values, so retaining the column is safer. Test both application rollback and schema reversal in staging. Preserve the original migration file/history; do not put a down script in the automatically applied migrations directory or use `migration down` against production.

## PostgreSQL references

- [ALTER TABLE: constant-default metadata path](https://www.postgresql.org/docs/17/sql-altertable.html)
- [LOCK: NOWAIT and transaction lifetime](https://www.postgresql.org/docs/17/sql-lock.html)
- [Supabase database migrations](https://supabase.com/docs/guides/deployment/database-migrations)
