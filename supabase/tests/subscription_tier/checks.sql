-- Run after the fixture and migration, as the disposable database owner.
-- All test writes roll back. This is not a migration or a pgTAP test.
BEGIN;
DO $checks$
DECLARE
    column_info record;
BEGIN
    IF current_database() NOT LIKE 'subscription_tier_test%' THEN
        RAISE EXCEPTION 'Use a disposable database named subscription_tier_test*';
    END IF;

    SELECT * INTO STRICT column_info FROM information_schema.columns
      WHERE table_schema = 'public' AND table_name = 'users'
        AND column_name = 'subscription_tier';
    IF column_info.data_type <> 'character varying'
       OR column_info.character_maximum_length <> 50
       OR column_info.is_nullable <> 'NO' THEN
        RAISE EXCEPTION 'Incorrect subscription_tier type/nullability';
    END IF;
    IF (SELECT count(*) FROM public.users WHERE id IN (
        '00000000-0000-4000-8000-000000000001',
        '00000000-0000-4000-8000-000000000002'
    ) AND subscription_tier = 'free') <> 2 THEN
        RAISE EXCEPTION 'Existing users did not become free';
    END IF;
    IF EXISTS (SELECT FROM public.users WHERE subscription_tier IS NULL) THEN
        RAISE EXCEPTION 'Null tier found';
    END IF;

    BEGIN
        INSERT INTO public.users (email, subscription_tier)
            VALUES ('invalid-null@example.invalid', NULL);
        RAISE EXCEPTION 'Explicit NULL was accepted';
    EXCEPTION WHEN not_null_violation THEN NULL;
    END;
    BEGIN
        INSERT INTO public.users (email, subscription_tier)
            VALUES ('invalid-length@example.invalid', repeat('x', 51));
        RAISE EXCEPTION 'A 51-character tier was accepted';
    EXCEPTION WHEN string_data_right_truncation THEN NULL;
    END;
    INSERT INTO public.users (email, subscription_tier)
        VALUES ('valid-length@example.invalid', repeat('x', 50));
END;
$checks$;

SET LOCAL ROLE anon;
INSERT INTO public.users (email) VALUES ('anon-legacy@example.invalid');
UPDATE public.users SET name = 'Legacy client update'
    WHERE email = 'anon-legacy@example.invalid';
DO $anon_denied$
BEGIN
    BEGIN
        INSERT INTO public.users (email, subscription_tier)
            VALUES ('anon-paid@example.invalid', 'pro');
        RAISE EXCEPTION 'anon assigned a paid tier';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        UPDATE public.users SET subscription_tier = 'pro'
            WHERE email = 'anon-legacy@example.invalid';
        RAISE EXCEPTION 'anon updated a tier';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$anon_denied$;
RESET ROLE;

SET LOCAL ROLE authenticated;
INSERT INTO public.users (email, name) VALUES ('authenticated-legacy@example.invalid', 'Legacy');
UPDATE public.users SET name = 'Still writable'
    WHERE email = 'authenticated-legacy@example.invalid';
-- Legacy upserts use only old columns and must continue to work.
INSERT INTO public.users (email, name) VALUES ('authenticated-legacy@example.invalid', 'Upserted')
    ON CONFLICT (email) DO UPDATE SET name = EXCLUDED.name;
DO $authenticated_denied$
BEGIN
    BEGIN
        INSERT INTO public.users (email, subscription_tier)
            VALUES ('authenticated-paid@example.invalid', 'pro');
        RAISE EXCEPTION 'authenticated assigned a paid tier';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    BEGIN
        UPDATE public.users SET subscription_tier = 'pro'
            WHERE email = 'authenticated-legacy@example.invalid';
        RAISE EXCEPTION 'authenticated updated a tier';
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
END;
$authenticated_denied$;
RESET ROLE;

DO $defaults$
BEGIN
    IF (SELECT count(*) FROM public.users
          WHERE email IN ('anon-legacy@example.invalid', 'authenticated-legacy@example.invalid')
            AND subscription_tier = 'free') <> 2 THEN
        RAISE EXCEPTION 'Legacy client inserts did not default to free';
    END IF;
END;
$defaults$;

SET LOCAL ROLE service_role;
INSERT INTO public.users (email, subscription_tier) VALUES ('backend-paid@example.invalid', 'pro');
UPDATE public.users SET subscription_tier = 'pro'
    WHERE email = 'authenticated-legacy@example.invalid';
RESET ROLE;

DO $backend$
BEGIN
    IF (SELECT count(*) FROM public.users
          WHERE email IN ('backend-paid@example.invalid', 'authenticated-legacy@example.invalid')
            AND subscription_tier = 'pro') <> 2 THEN
        RAISE EXCEPTION 'Privileged backend tier writes failed';
    END IF;
END;
$backend$;
ROLLBACK;
