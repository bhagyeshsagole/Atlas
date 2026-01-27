-- Migration: Friend compare + leaderboard RPCs + per-session display unit
-- Date: 2027-01-23

-- ============================================================================
-- 1) Per-session display unit (persist the unit used when logging)
-- ============================================================================

alter table public.workout_sessions
  add column if not exists display_unit text not null default 'kg';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'workout_sessions_display_unit_check') then
    alter table public.workout_sessions
      add constraint workout_sessions_display_unit_check
      check (display_unit in ('kg','lb'));
  end if;
end$$;

-- ============================================================================
-- 2) Helper: streaks (current + best) using distinct workout days
-- ============================================================================

create or replace function public.calc_streaks(target_user_id uuid)
returns table(current_streak int, best_streak int)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  prev_day date := null;
  streak int := 0;
begin
  current_streak := 0;
  best_streak := 0;

  for prev_day in
    select distinct date_trunc('day', ended_at)::date as workout_day
    from public.workout_sessions
    where user_id = target_user_id
      and ended_at is not null
      and deleted_at is null
    order by workout_day desc
  loop
    if current_streak = 0 then
      if prev_day >= current_date - 1 then
        streak := 1;
      else
        streak := 0;
      end if;
    else
      if (current_date - prev_day) = current_streak then
        streak := streak + 1;
      elsif (current_date - prev_day) = current_streak + 1 then
        streak := streak + 1;
      else
        -- gap detected; keep best
        if streak > best_streak then best_streak := streak; end if;
        exit;
      end if;
    end if;
    current_streak := streak;
    if streak > best_streak then best_streak := streak; end if;
  end loop;

  return next;
end;
$$;

grant execute on function public.calc_streaks(uuid) to authenticated;

-- ============================================================================
-- 3) Friend compare RPC (7d/30d/all + streaks)
-- ============================================================================

create or replace function public.get_friend_compare(friend_uuid uuid)
returns table (
  me_sessions_7d int,
  me_volume_7d_kg double precision,
  me_sets_7d int,
  me_reps_7d int,
  me_sessions_30d int,
  me_volume_30d_kg double precision,
  me_sets_30d int,
  me_reps_30d int,
  me_sessions_all int,
  me_volume_all_kg double precision,
  me_sets_all int,
  me_reps_all int,
  me_current_streak int,
  me_best_streak int,
  me_last_workout_at timestamptz,
  friend_sessions_7d int,
  friend_volume_7d_kg double precision,
  friend_sets_7d int,
  friend_reps_7d int,
  friend_sessions_30d int,
  friend_volume_30d_kg double precision,
  friend_sets_30d int,
  friend_reps_30d int,
  friend_sessions_all int,
  friend_volume_all_kg double precision,
  friend_sets_all int,
  friend_reps_all int,
  friend_current_streak int,
  friend_best_streak int,
  friend_last_workout_at timestamptz
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := auth.uid();
  cutoff_7d timestamptz := now() - interval '7 days';
  cutoff_30d timestamptz := now() - interval '30 days';
  vol_column text;
begin
  if caller_id is null then
    return;
  end if;

  if not public.is_friend(caller_id, friend_uuid) then
    return;
  end if;

  -- Determine volume column at runtime (total_volume_kg preferred, fallback volume_kg)
  select case
    when exists (
      select 1 from information_schema.columns
      where table_schema = 'public'
        and table_name = 'workout_sessions'
        and column_name = 'total_volume_kg'
    ) then 'total_volume_kg'
    else 'volume_kg'
  end into vol_column;

  return query
  with base as (
    select
      ws.user_id,
      ws.ended_at,
      ws.total_sets,
      ws.total_reps,
      coalesce(
        (case vol_column when 'total_volume_kg' then ws.total_volume_kg else ws.volume_kg end),
        0
      ) as volume_kg
    from public.workout_sessions ws
    where ws.deleted_at is null
      and ws.ended_at is not null
      and ws.user_id in (caller_id, friend_uuid)
  ),
  agg as (
    select
      user_id,
      count(*) filter (where ended_at >= cutoff_7d) as sessions_7d,
      sum(volume_kg) filter (where ended_at >= cutoff_7d) as volume_7d,
      sum(total_sets) filter (where ended_at >= cutoff_7d) as sets_7d,
      sum(total_reps) filter (where ended_at >= cutoff_7d) as reps_7d,
      count(*) filter (where ended_at >= cutoff_30d) as sessions_30d,
      sum(volume_kg) filter (where ended_at >= cutoff_30d) as volume_30d,
      sum(total_sets) filter (where ended_at >= cutoff_30d) as sets_30d,
      sum(total_reps) filter (where ended_at >= cutoff_30d) as reps_30d,
      count(*) as sessions_all,
      sum(volume_kg) as volume_all,
      sum(total_sets) as sets_all,
      sum(total_reps) as reps_all,
      max(ended_at) as last_workout_at
    from base
    group by user_id
  ),
  my_streak as (select * from public.calc_streaks(caller_id)),
  fr_streak as (select * from public.calc_streaks(friend_uuid))
  select
    coalesce(m.sessions_7d, 0)::int,
    coalesce(m.volume_7d, 0)::double precision,
    coalesce(m.sets_7d, 0)::int,
    coalesce(m.reps_7d, 0)::int,
    coalesce(m.sessions_30d, 0)::int,
    coalesce(m.volume_30d, 0)::double precision,
    coalesce(m.sets_30d, 0)::int,
    coalesce(m.reps_30d, 0)::int,
    coalesce(m.sessions_all, 0)::int,
    coalesce(m.volume_all, 0)::double precision,
    coalesce(m.sets_all, 0)::int,
    coalesce(m.reps_all, 0)::int,
    coalesce(ms.current_streak, 0),
    coalesce(ms.best_streak, 0),
    m.last_workout_at,
    coalesce(f.sessions_7d, 0)::int,
    coalesce(f.volume_7d, 0)::double precision,
    coalesce(f.sets_7d, 0)::int,
    coalesce(f.reps_7d, 0)::int,
    coalesce(f.sessions_30d, 0)::int,
    coalesce(f.volume_30d, 0)::double precision,
    coalesce(f.sets_30d, 0)::int,
    coalesce(f.reps_30d, 0)::int,
    coalesce(f.sessions_all, 0)::int,
    coalesce(f.volume_all, 0)::double precision,
    coalesce(f.sets_all, 0)::int,
    coalesce(f.reps_all, 0)::int,
    coalesce(fs.current_streak, 0),
    coalesce(fs.best_streak, 0),
    f.last_workout_at
  from agg m
  full join agg f on f.user_id = friend_uuid
  left join my_streak ms on true
  left join fr_streak fs on true
  where m.user_id = caller_id or m.user_id is null;
end;
$$;

grant execute on function public.get_friend_compare(uuid) to authenticated;

-- ============================================================================
-- 4) Friends leaderboard RPC
-- ============================================================================

create or replace function public.get_friends_leaderboard(mode text, window_days int default 7)
returns table (
  friend_id uuid,
  username text,
  value double precision,
  rank int
)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  caller_id uuid := auth.uid();
  cutoff_ts timestamptz;
  vol_column text;
begin
  if caller_id is null then
    return;
  end if;

  if window_days > 0 then
    cutoff_ts := now() - (window_days || ' days')::interval;
  else
    cutoff_ts := '-infinity'::timestamptz;
  end if;

  -- Determine volume column at runtime
  select case
    when exists (
      select 1 from information_schema.columns
      where table_schema = 'public'
        and table_name = 'workout_sessions'
        and column_name = 'total_volume_kg'
    ) then 'total_volume_kg'
    else 'volume_kg'
  end into vol_column;

  return query
  with edges as (
    select user_b as fid from public.friends where user_a = caller_id
    union
    select user_a as fid from public.friends where user_b = caller_id
    union
    select caller_id as fid
  ),
  base as (
    select
      ws.user_id,
      ws.ended_at,
      coalesce(
        (case vol_column when 'total_volume_kg' then ws.total_volume_kg else ws.volume_kg end),
        0
      ) as volume_kg
    from public.workout_sessions ws
    join edges e on e.fid = ws.user_id
    where ws.deleted_at is null
      and ws.ended_at is not null
      and ws.ended_at >= cutoff_ts
  ),
  streaks as (
    select e.fid as user_id, cs.current_streak
    from edges e
    cross join public.calc_streaks(e.fid) cs
  ),
  stats as (
    select
      e.fid as user_id,
      coalesce(count(b.*), 0)::double precision as sessions,
      coalesce(sum(b.volume_kg), 0)::double precision as volume,
      coalesce(max(s.current_streak), 0)::double precision as streak
    from edges e
    left join base b on b.user_id = e.fid
    left join streaks s on s.user_id = e.fid
    group by e.fid
  ),
  ranked as (
    select
      s.user_id as friend_id,
      p.username,
      case lower(mode)
        when 'volume' then s.volume
        when 'sessions' then s.sessions
        when 'streak' then s.streak
        else 0
      end as value,
      dense_rank() over (
        order by
          case lower(mode)
            when 'volume' then s.volume
            when 'sessions' then s.sessions
            when 'streak' then s.streak
            else 0
          end desc
      ) as rank
    from stats s
    left join public.profiles p on p.id = s.user_id
  )
  select friend_id, username, value, rank
  from ranked
  where lower(mode) in ('volume','sessions','streak')
  order by rank, friend_id;
end;
$$;

grant execute on function public.get_friends_leaderboard(text, int) to authenticated;

-- ============================================================================
-- 5) Minimal friend_summaries view (viewer scoped, minimal columns)
-- ============================================================================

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

-- ============================================================================
-- 6) Schema cache reload
-- ============================================================================

notify pgrst, 'reload schema';
