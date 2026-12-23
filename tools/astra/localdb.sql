-- Stand-ins for the parts of Supabase that the migrations expect.
-- They exist only in the throwaway cluster that localdb.py creates.
create role anon nologin noinherit;
create role authenticated nologin noinherit;
create role service_role nologin noinherit bypassrls;
create role authenticator login noinherit;
grant anon, authenticated, service_role to authenticator;

create schema extensions;
create schema auth;
create schema net;
create schema vault;
grant usage on schema public, extensions, auth to anon, authenticated, service_role;

create table auth.users (
    id uuid primary key default gen_random_uuid(),
    email text unique,
    raw_user_meta_data jsonb not null default '{}',
    created_at timestamptz not null default now()
);

create function auth.jwt() returns jsonb language sql stable as $$
    select coalesce(nullif(current_setting('request.jwt.claims', true), ''), '{}')::jsonb
$$;
create function auth.uid() returns uuid language sql stable as $$
    select nullif(coalesce(nullif(current_setting('request.jwt.claim.sub', true), ''), auth.jwt() ->> 'sub'), '')::uuid
$$;
create function auth.role() returns text language sql stable as $$
    select coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), auth.jwt() ->> 'role')
$$;

-- Records each webhook instead of sending it.
create table net.sent (
    id bigint generated always as identity primary key,
    url text not null, headers jsonb not null, body jsonb not null
);
create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}',
                              headers jsonb default '{}', timeout_milliseconds integer default 5000)
returns bigint language sql as $$
    insert into net.sent (url, headers, body) values (url, headers, body) returning id
$$;

create table vault.decrypted_secrets (
    name text, decrypted_secret text, created_at timestamptz not null default now()
);

create publication supabase_realtime;

-- Supabase grants table access to both client roles and leaves the decision to row policies.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;

-- 20260329030000 uses this function, but no migration creates it.
create function public.update_updated_at_column() returns trigger language plpgsql as $$
begin
    new.updated_at = now();
    return new;
end $$;
