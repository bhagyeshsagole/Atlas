-- Rebuild friend_summaries to use the actual friends table (not friendships).
-- Includes both directions of the edge and computes activity from workout_sessions.
-- Columns: user_id (viewer), friend_id, username, last_workout_at, workouts_7d.

create or replace function public.is_friend(viewer uuid, owner uuid)
returns boolean
language sql
stable
as $$
  select exists (
    select 1 from public.friends f
    where (f.user_a = viewer and f.user_b = owner)
       or (f.user_b = viewer and f.user_a = owner)
  );
$$;

create or replace view public.friend_summaries as
with edges as (
  select user_a as user_id, user_b as friend_id from public.friends
  union all
  select user_b as user_id, user_a as friend_id from public.friends
),
activity as (
  select
    ws.user_id,
    max(ws.ended_at) as last_workout_at,
    count(*) filter (where ws.ended_at >= now() - interval '7 days') as workouts_7d
  from public.workout_sessions ws
  where ws.ended_at is not null
  group by ws.user_id
)
select
  e.user_id,
  e.friend_id,
  p.username,
  a.last_workout_at,
  coalesce(a.workouts_7d, 0) as workouts_7d
from edges e
left join public.profiles p on p.id = e.friend_id
left join activity a on a.user_id = e.friend_id;

grant select on public.friend_summaries to authenticated;
notify pgrst, 'reload schema';
