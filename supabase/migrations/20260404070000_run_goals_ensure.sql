-- Idempotent: ensure run_goals table exists with all required columns and constraints.
-- Safe to re-run if the table was already created by 20260403040000_run_goals.sql.

create table if not exists public.run_goals (
    id                       uuid primary key default gen_random_uuid(),
    user_id                  uuid not null references public.users(id) on delete cascade,
    goal_type                text not null,
    target_distance_km       float null,
    target_duration_seconds  int null,
    target_pace_sec_per_km   int null,
    pace_basis               text null,
    pace_basis_value         float null,
    created_at               timestamptz not null default now(),
    updated_at               timestamptz not null default now()
);

-- Add unique constraint if missing (needed for upsert onConflict)
do $$
begin
    if not exists (
        select 1 from pg_constraint
        where conname = 'run_goals_unique_user_type'
    ) then
        alter table public.run_goals
            add constraint run_goals_unique_user_type unique (user_id, goal_type);
    end if;
end $$;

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
