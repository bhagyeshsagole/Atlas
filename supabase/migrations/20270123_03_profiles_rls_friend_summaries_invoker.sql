-- Migration: Address Security Advisor (profiles RLS + friend_summaries security invoker)
-- Date: 2027-01-23

-- 1) Enable RLS on profiles and add policies

alter table public.profiles enable row level security;

drop policy if exists "profiles_select_self_or_friend" on public.profiles;
drop policy if exists "profiles_insert_self_only" on public.profiles;
drop policy if exists "profiles_update_self_only" on public.profiles;

create policy "profiles_select_self_or_friend" on public.profiles
for select
to authenticated
using (
  id = auth.uid()
  or public.is_friend(auth.uid(), id)
);

create policy "profiles_insert_self_only" on public.profiles
for insert
to authenticated
with check (id = auth.uid());

create policy "profiles_update_self_only" on public.profiles
for update
to authenticated
using (id = auth.uid())
with check (id = auth.uid());

grant select, insert, update on public.profiles to authenticated;

-- 2) Recreate friend_summaries as security invoker (minimal columns)

create or replace view public.friend_summaries
with (security_invoker = true)
as
with edges as (
  select user_a as viewer_id, user_b as friend_id from public.friends where user_a = auth.uid()
  union all
  select user_b as viewer_id, user_a as friend_id from public.friends where user_b = auth.uid()
),
activity as (
  select
    ws.user_id,
    max(ws.ended_at) as last_workout_at,
    count(*) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null) as workouts_7d
  from public.workout_sessions ws
  where ws.ended_at is not null
    and ws.deleted_at is null
  group by ws.user_id
)
select
  e.friend_id,
  p.username,
  a.last_workout_at,
  coalesce(a.workouts_7d, 0) as workouts_7d
from edges e
left join public.profiles p on p.id = e.friend_id
left join activity a on a.user_id = e.friend_id;

grant select on public.friend_summaries to authenticated;

-- 3) Schema cache reload

notify pgrst, 'reload schema';
