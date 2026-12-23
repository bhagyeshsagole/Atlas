-- WHOOP through its own API. Nothing here runs until the owner adds a client ID and secret.
-- Tokens stay on the server. The app can see that a connection exists and the days that came from it.

create table if not exists public.wearable_connections (
    user_id uuid not null references auth.users(id) on delete cascade,
    provider text not null check (provider in ('whoop')),
    provider_user text not null,
    access_token text not null,
    refresh_token text not null,
    expires_at timestamptz not null,
    scopes text not null,
    status text not null default 'connected' check (status in ('connected', 'needs_sign_in')),
    connected_at timestamptz not null default now(),
    last_sync_at timestamptz,
    -- WHOOP cancels both tokens when two refreshes run at once, so only one worker may refresh.
    refresh_locked_until timestamptz,
    primary key (user_id, provider),
    unique (provider, provider_user)
);

create table if not exists public.wearable_states (
    state text primary key,
    user_id uuid not null references auth.users(id) on delete cascade,
    created_at timestamptz not null default now()
);

create table if not exists public.wearable_events (
    provider text not null,
    trace_id text not null,
    kind text not null,
    item_id text not null,
    provider_user text not null,
    received_at timestamptz not null default now(),
    processed_at timestamptz,
    primary key (provider, trace_id),
    -- Disconnecting or deleting the account removes these too.
    foreign key (provider, provider_user) references public.wearable_connections (provider, provider_user) on delete cascade
);
create index if not exists wearable_events_person_idx on public.wearable_events (provider, provider_user);

create table if not exists public.wearable_days (
    user_id uuid not null references auth.users(id) on delete cascade,
    provider text not null,
    -- The day the athlete woke up, in the time zone WHOOP recorded.
    day date not null,
    sleep_id text,
    -- RMSSD in milliseconds. Never compare it with the SDNN that Apple Health stores.
    hrv_rmssd_ms double precision check (hrv_rmssd_ms > 0),
    resting_heart_rate double precision check (resting_heart_rate > 0),
    recovery_score double precision check (recovery_score between 0 and 100),
    sleep_hours double precision check (sleep_hours > 0 and sleep_hours <= 24),
    respiratory_rate double precision check (respiratory_rate > 0),
    is_calibrating boolean not null default false,
    updated_at timestamptz not null default now(),
    primary key (user_id, provider, day)
);
create index if not exists wearable_days_sleep_idx on public.wearable_days (user_id, sleep_id);

create table if not exists public.wearable_workouts (
    user_id uuid not null references auth.users(id) on delete cascade,
    provider text not null,
    id text not null,
    sport text,
    started_at timestamptz not null,
    ended_at timestamptz not null check (ended_at >= started_at),
    strain double precision check (strain between 0 and 21),
    average_heart_rate double precision,
    max_heart_rate double precision,
    energy_kcal double precision check (energy_kcal >= 0),
    distance_m double precision check (distance_m >= 0),
    updated_at timestamptz not null default now(),
    primary key (user_id, provider, id)
);
create index if not exists wearable_workouts_start_idx on public.wearable_workouts (user_id, started_at desc);

alter table public.wearable_connections enable row level security;
alter table public.wearable_states enable row level security;
alter table public.wearable_events enable row level security;
alter table public.wearable_days enable row level security;
alter table public.wearable_workouts enable row level security;
revoke all on public.wearable_connections, public.wearable_states, public.wearable_events, public.wearable_days, public.wearable_workouts from anon, authenticated;
grant select on public.wearable_days, public.wearable_workouts to authenticated;
-- Columns without the tokens. Row security still limits it to the athlete's own row.
grant select (user_id, provider, status, connected_at, last_sync_at) on public.wearable_connections to authenticated;

drop policy if exists "wearable_connections: own" on public.wearable_connections;
create policy "wearable_connections: own" on public.wearable_connections for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "wearable_days: own" on public.wearable_days;
create policy "wearable_days: own" on public.wearable_days for select to authenticated using (user_id = (select auth.uid()));
drop policy if exists "wearable_workouts: own" on public.wearable_workouts;
create policy "wearable_workouts: own" on public.wearable_workouts for select to authenticated using (user_id = (select auth.uid()));

-- Gives one worker a minute to refresh. False means that another one has it.
create or replace function public.lock_wearable_refresh(person uuid, source text)
returns boolean language plpgsql security definer set search_path = public as $$
begin
    update public.wearable_connections set refresh_locked_until = now() + interval '1 minute'
    where user_id = person and provider = source and (refresh_locked_until is null or refresh_locked_until < now());
    return found;
end $$;
revoke execute on function public.lock_wearable_refresh(uuid, text) from public, anon, authenticated;
grant execute on function public.lock_wearable_refresh(uuid, text) to service_role;

notify pgrst, 'reload schema';
