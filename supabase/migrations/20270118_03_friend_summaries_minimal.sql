-- Align friend_summaries with minimal schema (friend_id, username, last_workout_at, workouts_7d).
-- Uses public.friends as edge source; no drops of underlying tables.

create or replace view public.friend_summaries as
with edges as (
  select user_a as viewer_id, user_b as friend_id from public.friends
  union all
  select user_b as viewer_id, user_a as friend_id from public.friends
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
  e.friend_id,
  p.username,
  a.last_workout_at,
  coalesce(a.workouts_7d, 0) as workouts_7d
from edges e
join public.friends f on (f.user_a = e.viewer_id and f.user_b = e.friend_id)
left join public.profiles p on p.id = e.friend_id
left join activity a on a.user_id = e.friend_id;

grant select on public.friend_summaries to authenticated;
notify pgrst, 'reload schema';
