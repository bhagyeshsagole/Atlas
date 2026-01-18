-- Friend summaries view (security invoker) for safe friend‑readable aggregates.
-- Uses WITH (security_invoker = true) so RLS on underlying tables applies (Postgres 15+).
-- This view returns shareable workout stats for each friend pair.

create or replace view public.friend_summaries
with (security_invoker = true)
as
select
  f.user_a as user_id,
  f.user_b as friend_id,
  max(ws.ended_at) as last_workout_at,
  count(ws.*) filter (where ws.ended_at >= now() - interval '7 days') as weekly_workouts,
  coalesce(sum(ws.total_volume_kg) filter (where ws.ended_at >= now() - interval '7 days'), 0) as weekly_tonnage_kg,
  -- streak: consecutive days with at least one workout (simplified as days in last 30 with workout)
  count(distinct date_trunc('day', ws.ended_at)) filter (where ws.ended_at >= now() - interval '30 days') as streak_days,
  now() as updated_at
from public.friends f
join public.workout_sessions ws on ws.user_id = f.user_b
where ws.deleted_at is null
  and ws.ended_at is not null
group by f.user_a, f.user_b
union all
-- reciprocal direction
select
  f.user_b as user_id,
  f.user_a as friend_id,
  max(ws.ended_at) as last_workout_at,
  count(ws.*) filter (where ws.ended_at >= now() - interval '7 days') as weekly_workouts,
  coalesce(sum(ws.total_volume_kg) filter (where ws.ended_at >= now() - interval '7 days'), 0) as weekly_tonnage_kg,
  count(distinct date_trunc('day', ws.ended_at)) filter (where ws.ended_at >= now() - interval '30 days') as streak_days,
  now() as updated_at
from public.friends f
join public.workout_sessions ws on ws.user_id = f.user_a
where ws.deleted_at is null
  and ws.ended_at is not null
group by f.user_a, f.user_b;

-- Grant select to authenticated users (RLS will enforce friend access via the view's security invoker).
grant select on public.friend_summaries to authenticated;

-- Notify PostgREST to reload schema (optional, comment for manual execution)
-- select pg_notify('pgrst', 'reload schema');
