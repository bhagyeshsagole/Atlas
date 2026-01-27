-- Ensure friend_summaries view exists in public schema and force PostgREST schema reload.

create or replace view public.friend_summaries
with (security_invoker = true)
as
select
  f.user_a as user_id,
  f.user_b as friend_id,
  max(ws.ended_at) as last_workout_at,
  count(ws.*) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null) as weekly_workouts,
  coalesce(sum(ws.total_volume_kg) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null), 0) as weekly_tonnage_kg,
  count(distinct date_trunc('day', ws.ended_at)) filter (where ws.ended_at >= now() - interval '30 days' and ws.deleted_at is null) as streak_days,
  now() as updated_at
from public.friends f
join public.workout_sessions ws on ws.user_id = f.user_b
where ws.deleted_at is null
  and ws.ended_at is not null
group by f.user_a, f.user_b
union all
select
  f.user_b as user_id,
  f.user_a as friend_id,
  max(ws.ended_at) as last_workout_at,
  count(ws.*) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null) as weekly_workouts,
  coalesce(sum(ws.total_volume_kg) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null), 0) as weekly_tonnage_kg,
  count(distinct date_trunc('day', ws.ended_at)) filter (where ws.ended_at >= now() - interval '30 days' and ws.deleted_at is null) as streak_days,
  now() as updated_at
from public.friends f
join public.workout_sessions ws on ws.user_id = f.user_a
where ws.deleted_at is null
  and ws.ended_at is not null
group by f.user_a, f.user_b;

grant select on public.friend_summaries to authenticated;

-- Force PostgREST to refresh schema cache so the view is discoverable.
notify pgrst, 'reload schema';
