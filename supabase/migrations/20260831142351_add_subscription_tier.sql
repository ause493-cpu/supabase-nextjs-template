-- Subscription Tier V2
-- Source: https://app.notion.com/p/396d473a25a480389bd9f4a1a2cfcdcc
--
-- PostgreSQL 17 stores a constant column default in table metadata, so this
-- statement does not rewrite or backfill public.users. ALTER TABLE still needs
-- a brief ACCESS EXCLUSIVE catalog lock; lock_timeout makes the migration fail
-- cleanly instead of waiting behind traffic and extending lock contention.

begin;

set local lock_timeout = '5s';
set local statement_timeout = '30s';

alter table public.users
  add column subscription_tier varchar(50) default 'free' not null;

comment on column public.users.subscription_tier is
  'Application subscription tier; existing and new users default to free.';

commit;
