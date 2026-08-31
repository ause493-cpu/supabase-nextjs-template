-- Synthetic fixture only. Never run against a deployed database.
BEGIN;
DO $guard$
BEGIN
    IF current_database() NOT LIKE 'subscription_tier_test%' THEN
        RAISE EXCEPTION 'Use a disposable database named subscription_tier_test*';
    END IF;
END;
$guard$;

-- Deliberately fail if users already exists; never replace production data.
CREATE TABLE public.users (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    email varchar(255) NOT NULL UNIQUE,
    name varchar(100),
    created_at timestamptz DEFAULT CURRENT_TIMESTAMP
);

DO $roles$
BEGIN
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'anon') THEN
        CREATE ROLE anon;
    END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'authenticated') THEN
        CREATE ROLE authenticated;
    END IF;
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'service_role') THEN
        CREATE ROLE service_role;
    END IF;
END;
$roles$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT ALL ON TABLE public.users TO anon, authenticated, service_role;

INSERT INTO public.users (id, email, name, created_at) VALUES
    ('00000000-0000-4000-8000-000000000001', 'legacy-one@example.invalid', 'Legacy One', '2026-01-01 00:00:00+00'),
    ('00000000-0000-4000-8000-000000000002', 'legacy-two@example.invalid', NULL, NULL);
COMMIT;
