-- Guardrails for persistence of goals and run context across auth/session changes.
-- Ensures schema + RLS are aligned for:
--   1) lifting goals  -> public.pr_goals
--   2) running goals  -> public.run_goals
--   3) run tags/notes -> public.workouts(workout_subtype, notes)
--   4) run metrics    -> public.run_details

-- ---------------------------------------------------------------------------
-- workouts columns used by run context
-- ---------------------------------------------------------------------------
alter table if exists public.workouts
    add column if not exists workout_subtype text,
    add column if not exists notes text;

create index if not exists idx_workouts_user_type_started
    on public.workouts(user_id, workout_type, started_at desc);

-- ---------------------------------------------------------------------------
-- run_details table used for run metrics tied to workouts
-- ---------------------------------------------------------------------------
create table if not exists public.run_details (
    id                      uuid primary key default gen_random_uuid(),
    workout_id              uuid not null unique references public.workouts(id) on delete cascade,
    distance_km             float not null,
    avg_pace_sec_per_km     int null,
    avg_heart_rate          int null,
    max_heart_rate          int null,
    elevation_gain_m        float null,
    splits_json             jsonb null,
    route_data              jsonb null
);

create unique index if not exists idx_run_details_workout_unique
    on public.run_details(workout_id);

alter table public.run_details enable row level security;

drop policy if exists "run_details: select via workout" on public.run_details;
drop policy if exists "run_details: insert via workout" on public.run_details;
drop policy if exists "run_details: update via workout" on public.run_details;
drop policy if exists "run_details: delete via workout" on public.run_details;

create policy "run_details: select via workout" on public.run_details
for select using (
    exists (
        select 1
        from public.workouts w
        where w.id = workout_id
          and lower(w.user_id::text) = lower(auth.uid()::text)
    )
);

create policy "run_details: insert via workout" on public.run_details
for insert with check (
    exists (
        select 1
        from public.workouts w
        where w.id = workout_id
          and lower(w.user_id::text) = lower(auth.uid()::text)
    )
);

create policy "run_details: update via workout" on public.run_details
for update using (
    exists (
        select 1
        from public.workouts w
        where w.id = workout_id
          and lower(w.user_id::text) = lower(auth.uid()::text)
    )
);

create policy "run_details: delete via workout" on public.run_details
for delete using (
    exists (
        select 1
        from public.workouts w
        where w.id = workout_id
          and lower(w.user_id::text) = lower(auth.uid()::text)
    )
);

-- ---------------------------------------------------------------------------
-- lifting goals persistence
-- ---------------------------------------------------------------------------
do $$
begin
    if not exists (
        select 1
        from pg_constraint
        where conname = 'unique_user_exercise_goal'
    ) then
        alter table public.pr_goals
            add constraint unique_user_exercise_goal unique (user_id, exercise_id);
    end if;
end $$;

create index if not exists idx_pr_goals_user_exercise
    on public.pr_goals(user_id, exercise_id);

alter table public.pr_goals enable row level security;

drop policy if exists "pr_goals: select own" on public.pr_goals;
drop policy if exists "pr_goals: insert own" on public.pr_goals;
drop policy if exists "pr_goals: update own" on public.pr_goals;
drop policy if exists "pr_goals: delete own" on public.pr_goals;

create policy "pr_goals: select own" on public.pr_goals
for select using (lower(user_id::text) = lower(auth.uid()::text));

create policy "pr_goals: insert own" on public.pr_goals
for insert with check (lower(user_id::text) = lower(auth.uid()::text));

create policy "pr_goals: update own" on public.pr_goals
for update using (lower(user_id::text) = lower(auth.uid()::text));

create policy "pr_goals: delete own" on public.pr_goals
for delete using (lower(user_id::text) = lower(auth.uid()::text));

-- ---------------------------------------------------------------------------
-- running goals persistence
-- ---------------------------------------------------------------------------
create table if not exists public.run_goals (
    id                       uuid primary key default gen_random_uuid(),
    user_id                  uuid not null references public.users(id) on delete cascade,
    goal_type                text not null check (goal_type in ('distance', 'duration', 'pace')),
    target_distance_km       float null,
    target_duration_seconds  int null,
    target_pace_sec_per_km   int null,
    pace_basis               text null check (pace_basis in ('distance', 'duration')),
    pace_basis_value         float null,
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now(),

    constraint run_goals_unique_user_type unique (user_id, goal_type),

    constraint run_goals_distance_check check (
        goal_type <> 'distance' or (target_distance_km is not null and target_distance_km > 0)
    ),
    constraint run_goals_duration_check check (
        goal_type <> 'duration' or (target_duration_seconds is not null and target_duration_seconds > 0)
    ),
    constraint run_goals_pace_check check (
        goal_type <> 'pace' or (
            target_pace_sec_per_km is not null and target_pace_sec_per_km > 0 and
            pace_basis is not null and
            pace_basis_value is not null and pace_basis_value > 0
        )
    )
);

create index if not exists idx_run_goals_user
    on public.run_goals(user_id);

alter table public.run_goals enable row level security;

drop policy if exists "run_goals: select own" on public.run_goals;
drop policy if exists "run_goals: insert own" on public.run_goals;
drop policy if exists "run_goals: update own" on public.run_goals;
drop policy if exists "run_goals: delete own" on public.run_goals;

create policy "run_goals: select own" on public.run_goals
for select using (lower(user_id::text) = lower(auth.uid()::text));

create policy "run_goals: insert own" on public.run_goals
for insert with check (lower(user_id::text) = lower(auth.uid()::text));

create policy "run_goals: update own" on public.run_goals
for update using (lower(user_id::text) = lower(auth.uid()::text));

create policy "run_goals: delete own" on public.run_goals
for delete using (lower(user_id::text) = lower(auth.uid()::text));
