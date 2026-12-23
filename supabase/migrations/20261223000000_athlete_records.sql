-- Private records behind the new engines. Only the athlete can read or change them.
-- Every statement can run twice.

-- Keeps the newest edit when two devices send the same row in the wrong order.
create or replace function public.keep_newest_edit()
returns trigger language plpgsql set search_path = public as $$
begin
    -- A phone with a wrong clock would otherwise win forever.
    if new.edited_at > now() + interval '5 minutes' then new.edited_at := now(); end if;
    if tg_op = 'UPDATE' and new.edited_at < old.edited_at then return null; end if;
    return new;
end $$;

-- 1. Documents that only the app understands ----------------------------------------
create table if not exists public.athlete_records (
    id uuid primary key,
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    kind text not null check (kind in (
        'gym_profile', 'movement_setup', 'climb_project', 'hang_session', 'hand_check', 'athlete_mode', 'race',
        'race_budget', 'race_fuel', 'race_checklist', 'gear', 'shoe', 'swim_test', 'open_water_swim', 'brick',
        'meal_template', 'studio_project', 'progression_goal', 'crag_conditions', 'preferences')),
    payload jsonb not null check (jsonb_typeof(payload) = 'object' and octet_length(payload::text) <= 100000),
    happened_at timestamptz not null default now(),
    edited_at timestamptz not null default now(),
    -- Set instead of deleting the row, so another device learns about it.
    deleted_at timestamptz
);
create index if not exists athlete_records_owner_idx on public.athlete_records (user_id, kind, happened_at desc);
create index if not exists athlete_records_sync_idx on public.athlete_records (user_id, edited_at);

-- 2. Daily logs that need to be searched --------------------------------------------
create table if not exists public.journal_entries (
    id uuid primary key,
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    day date not null,
    tag text not null check (tag ~ '^[a-z][a-zA-Z]{1,31}$'),
    level smallint check (level between 1 and 5),
    region text check (char_length(region) <= 32),
    note text check (char_length(note) <= 1000),
    edited_at timestamptz not null default now(),
    unique (user_id, day, tag)
);

-- A day without a row wasn't journaled. That is different from a day without tags.
create table if not exists public.journal_days (
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    day date not null,
    edited_at timestamptz not null default now(),
    primary key (user_id, day)
);

create table if not exists public.intake_logs (
    id uuid primary key,
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    kind text not null check (kind in ('water', 'caffeine', 'electrolytes', 'supplement')),
    amount double precision not null check (amount > 0 and amount <= 20000),
    name text check (char_length(name) <= 80),
    logged_at timestamptz not null,
    edited_at timestamptz not null default now()
);
create index if not exists intake_logs_owner_idx on public.intake_logs (user_id, logged_at desc);

create table if not exists public.body_weights (
    id uuid primary key,
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    day date not null,
    kg double precision not null check (kg > 20 and kg < 400),
    source text not null default 'manual' check (source in ('manual', 'health')),
    edited_at timestamptz not null default now(),
    unique (user_id, day, source)
);

-- The athlete's own answer to "Is this everything you ate?"
create table if not exists public.nutrition_days (
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    day date not null,
    is_complete boolean not null,
    edited_at timestamptz not null default now(),
    primary key (user_id, day)
);

create table if not exists public.workout_extras (
    workout_id uuid primary key references public.workouts(id) on delete cascade,
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    effort double precision check (effort between 1 and 10),
    song text check (char_length(song) <= 200),
    vibe text check (char_length(vibe) <= 500),
    shoe_id uuid,
    gym_id uuid,
    brick_id uuid,
    leg smallint check (leg between 1 and 10),
    swim jsonb check (octet_length(swim::text) <= 100000),
    edited_at timestamptz not null default now()
);
create index if not exists workout_extras_owner_idx on public.workout_extras (user_id);
create index if not exists workout_extras_brick_idx on public.workout_extras (brick_id) where brick_id is not null;

do $$
declare name text;
begin
    foreach name in array array['athlete_records', 'journal_entries', 'journal_days', 'intake_logs', 'body_weights', 'nutrition_days', 'workout_extras'] loop
        execute format('alter table public.%I enable row level security', name);
        execute format('drop policy if exists "%s: own" on public.%I', name, name);
        execute format('create policy "%s: own" on public.%I for all to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()))', name, name);
        execute format('revoke all on public.%I from anon', name);
        execute format('drop trigger if exists trg_keep_newest_edit on public.%I', name);
        execute format('create trigger trg_keep_newest_edit before insert or update on public.%I for each row execute function public.keep_newest_edit()', name);
    end loop;
end $$;

-- An extra row can only describe the athlete's own workout.
drop policy if exists "workout_extras: own" on public.workout_extras;
create policy "workout_extras: own" on public.workout_extras for all to authenticated
    using (user_id = (select auth.uid()))
    with check (user_id = (select auth.uid()) and exists (
        select from public.workouts w where w.id = workout_id and w.user_id = (select auth.uid())));

-- 3. More detail on sets and climbs -------------------------------------------------
-- All of it is optional. An older app keeps reading and writing these tables as before.
alter table public.workout_sets
    add column if not exists set_kind text check (set_kind in ('normal', 'warmup', 'drop', 'failure', 'myoRep', 'cluster', 'timed')),
    add column if not exists rir double precision check (rir between 0 and 10),
    add column if not exists seconds integer check (seconds between 1 and 7200),
    add column if not exists load_kind text check (load_kind in ('external', 'bodyweight', 'added', 'assisted')),
    add column if not exists side text check (side in ('left', 'right', 'both')),
    add column if not exists set_group uuid,
    add column if not exists tempo text check (char_length(tempo) <= 20);

alter table public.climbing_logs
    add column if not exists climb_mode text check (climb_mode in ('boulder', 'top_rope', 'lead', 'sport', 'trad')),
    add column if not exists place text check (place in ('indoor', 'outdoor')),
    -- `result` keeps its three values for older apps. An onsight is stored there as a flash.
    add column if not exists outcome text check (outcome in ('attempt', 'send', 'flash', 'onsight')),
    add column if not exists project_id uuid,
    add column if not exists high_point smallint check (high_point between 0 and 100),
    add column if not exists meters double precision check (meters > 0 and meters < 10000),
    add column if not exists note text check (char_length(note) <= 1000);

create index if not exists climbing_logs_project_idx on public.climbing_logs (user_id, project_id) where project_id is not null;

notify pgrst, 'reload schema';
