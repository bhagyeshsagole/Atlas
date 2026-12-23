-- Run goals for distance, duration, and pace targets.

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

create index if not exists idx_run_goals_user on public.run_goals(user_id);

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
