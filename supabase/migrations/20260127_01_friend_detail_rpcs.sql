-- Migration: Friend detail RPCs (recent sessions + compare)
-- Date: 2026-01-27

-- Drop old overloads to avoid ambiguous signatures
drop function if exists public.get_friend_recent_sessions(uuid);
drop function if exists public.get_friend_recent_sessions(uuid, int);
drop function if exists public.get_friend_recent_sessions(uuid, int, int);
drop function if exists public.get_friend_compare(uuid);
drop function if exists public.get_friend_compare(uuid, int);

-- ============================================================================
-- Helper: canonical friendship check (inline in each RPC)
-- Uses public.friends edge constrained by friends_canonical_order (user_a < user_b)
-- ============================================================================

-- ============================================================================
-- RPC: public.get_friend_recent_sessions
-- ============================================================================
create or replace function public.get_friend_recent_sessions(
  p_friend_id uuid,
  p_limit int default 5,
  p_window_days int default 28
)
returns table (
  session_id uuid,
  ended_at timestamptz,
  routine_title text,
  total_sets int,
  total_reps int,
  volume_kg numeric,
  detail_text text
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := auth.uid();
  cutoff_ts timestamptz := now() - (p_window_days || ' days')::interval;
begin
  if caller_id is null then
    raise exception 'not_authenticated';
  end if;

  if not exists (
    select 1 from public.friends f
    where (f.user_a = least(caller_id, p_friend_id) and f.user_b = greatest(caller_id, p_friend_id))
  ) then
    raise exception 'not_friends';
  end if;

  return query
  with target as (
    select
      ws.id as session_id,
      ws.ended_at,
      coalesce(nullif(ws.routine_title, ''), 'Workout') as routine_title,
      ws.total_sets,
      ws.total_reps,
      ws.total_volume_kg,
      ws.detail_text
    from public.workout_sessions ws
    where ws.user_id = p_friend_id
      and ws.deleted_at is null
      and ws.ended_at is not null
      and ws.ended_at >= cutoff_ts
    order by ws.ended_at desc nulls last
    limit p_limit
  ),
  set_agg as (
    select
      ss.session_id,
      count(*) as set_count,
      coalesce(sum(ss.reps), 0) as rep_count,
      coalesce(sum(coalesce(ss.weight_kg, 0) * coalesce(ss.reps, 0)), 0)::numeric as volume_kg
    from public.session_sets ss
    join target t on t.session_id = ss.session_id
    group by ss.session_id
  )
  select
    t.session_id,
    t.ended_at,
    t.routine_title,
    coalesce(t.total_sets, sa.set_count, 0) as total_sets,
    coalesce(t.total_reps, sa.rep_count, 0) as total_reps,
    coalesce(t.total_volume_kg, sa.volume_kg, 0)::numeric as volume_kg,
    t.detail_text
  from target t
  left join set_agg sa on sa.session_id = t.session_id
  order by t.ended_at desc nulls last;
end;
$$;

grant execute on function public.get_friend_recent_sessions(uuid, int, int) to authenticated;

-- ============================================================================
-- RPC: public.get_friend_compare
-- ============================================================================
create or replace function public.get_friend_compare(
  p_friend_id uuid,
  p_window_days int default 28
)
returns table (
  viewer_id uuid,
  friend_id uuid,
  viewer_sessions int,
  friend_sessions int,
  viewer_sets int,
  friend_sets int,
  viewer_reps int,
  friend_reps int,
  viewer_volume_kg numeric,
  friend_volume_kg numeric,
  viewer_streak_days int,
  friend_streak_days int,
  friend_last_workout_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := auth.uid();
  cutoff_ts timestamptz := now() - (p_window_days || ' days')::interval;
  friend_last timestamptz;
begin
  if caller_id is null then
    raise exception 'not_authenticated';
  end if;

  if not exists (
    select 1 from public.friends f
    where (f.user_a = least(caller_id, p_friend_id) and f.user_b = greatest(caller_id, p_friend_id))
  ) then
    raise exception 'not_friends';
  end if;

  select max(ws.ended_at)
  into friend_last
  from public.workout_sessions ws
  where ws.user_id = p_friend_id
    and ws.ended_at is not null
    and ws.deleted_at is null;

  return query
  with sessions as (
    select
      ws.id,
      ws.user_id,
      ws.ended_at,
      ws.total_sets,
      ws.total_reps,
      ws.total_volume_kg
    from public.workout_sessions ws
    where ws.user_id in (caller_id, p_friend_id)
      and ws.ended_at is not null
      and ws.deleted_at is null
      and ws.ended_at >= cutoff_ts
  ),
  set_agg as (
    select
      ss.session_id,
      count(*) as set_count,
      coalesce(sum(ss.reps), 0) as rep_count,
      coalesce(sum(coalesce(ss.weight_kg, 0) * coalesce(ss.reps, 0)), 0)::numeric as volume_kg
    from public.session_sets ss
    join sessions s on s.id = ss.session_id
    group by ss.session_id
  ),
  per_session as (
    select
      s.id,
      s.user_id,
      s.ended_at,
      coalesce(s.total_sets, sa.set_count, 0) as sets_count,
      coalesce(s.total_reps, sa.rep_count, 0) as reps_count,
      coalesce(s.total_volume_kg, sa.volume_kg, 0)::numeric as volume_kg
    from sessions s
    left join set_agg sa on sa.session_id = s.id
  ),
  agg as (
    select
      ps.user_id,
      count(distinct ps.id) as sessions_count,
      coalesce(sum(ps.sets_count), 0) as sets_count,
      coalesce(sum(ps.reps_count), 0) as reps_count,
      coalesce(sum(ps.volume_kg), 0)::numeric as volume_kg,
      count(distinct date_trunc('day', ps.ended_at)) as streak_days
    from per_session ps
    group by ps.user_id
  )
  select
    caller_id as viewer_id,
    p_friend_id as friend_id,
    coalesce(av.sessions_count, 0)::int as viewer_sessions,
    coalesce(af.sessions_count, 0)::int as friend_sessions,
    coalesce(av.sets_count, 0)::int as viewer_sets,
    coalesce(af.sets_count, 0)::int as friend_sets,
    coalesce(av.reps_count, 0)::int as viewer_reps,
    coalesce(af.reps_count, 0)::int as friend_reps,
    coalesce(av.volume_kg, 0)::numeric as viewer_volume_kg,
    coalesce(af.volume_kg, 0)::numeric as friend_volume_kg,
    coalesce(av.streak_days, 0)::int as viewer_streak_days,
    coalesce(af.streak_days, 0)::int as friend_streak_days,
    friend_last as friend_last_workout_at
  from (select 1) as singleton
  left join agg av on av.user_id = caller_id
  left join agg af on af.user_id = p_friend_id;
end;
$$;

grant execute on function public.get_friend_compare(uuid, int) to authenticated;

-- ============================================================================
-- Schema cache reload
-- ============================================================================
notify pgrst, 'reload schema';
