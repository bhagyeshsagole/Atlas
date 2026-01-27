-- Migration: Friends Leaderboard + Compare RPCs + Units Snapshot columns
-- Purpose: Add backend support for:
--   1) get_friends_leaderboard(window_days) - returns leaderboard rows for current user's friends
--   2) get_friend_compare(friend_uuid, window_days) - returns compare stats for one friend
--   3) entered_weight / entered_unit columns on session_sets for history-safe unit snapshot
-- No backfill of old rows; new columns are nullable.

-- ============================================================================
-- 1. Units Snapshot columns (NO backfill)
-- ============================================================================

-- Add entered_weight and entered_unit to session_sets (new rows only)
alter table public.session_sets
  add column if not exists entered_weight double precision null,
  add column if not exists entered_unit text null;

-- Add check constraint for entered_unit values
do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'session_sets_entered_unit_check'
  ) then
    alter table public.session_sets
      add constraint session_sets_entered_unit_check
      check (entered_unit is null or entered_unit in ('kg', 'lb'));
  end if;
end$$;

-- Also add to set_logs if it exists and is used
alter table public.set_logs
  add column if not exists entered_weight double precision null,
  add column if not exists entered_unit text null;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'set_logs_entered_unit_check'
  ) then
    alter table public.set_logs
      add constraint set_logs_entered_unit_check
      check (entered_unit is null or entered_unit in ('kg', 'lb'));
  end if;
end$$;


-- ============================================================================
-- 2. Helper: is_friend function (uses public.friends table)
-- ============================================================================

create or replace function public.is_friend(user1 uuid, user2 uuid)
returns boolean
language sql
stable
security definer
as $$
  select exists (
    select 1 from public.friends
    where (user_a = user1 and user_b = user2)
       or (user_a = user2 and user_b = user1)
  );
$$;

grant execute on function public.is_friend(uuid, uuid) to authenticated;


-- ============================================================================
-- 3. Streak calculation helper
-- ============================================================================

create or replace function public.calculate_streak_days(target_user_id uuid)
returns int
language plpgsql
stable
security definer
as $$
declare
  streak int := 0;
  prev_day date := null;
  cur_day date;
  rec record;
begin
  -- Get distinct workout dates, most recent first
  for rec in
    select distinct date_trunc('day', ended_at)::date as workout_day
    from public.workout_sessions
    where user_id = target_user_id
      and ended_at is not null
      and deleted_at is null
    order by workout_day desc
  loop
    cur_day := rec.workout_day;

    if prev_day is null then
      -- First day: check if it's today or yesterday to start counting
      if cur_day >= current_date - 1 then
        streak := 1;
        prev_day := cur_day;
      else
        -- Last workout was more than a day ago, streak is 0
        return 0;
      end if;
    elsif prev_day - cur_day = 1 then
      -- Consecutive day
      streak := streak + 1;
      prev_day := cur_day;
    else
      -- Gap in days, stop counting
      exit;
    end if;
  end loop;

  return streak;
end;
$$;

grant execute on function public.calculate_streak_days(uuid) to authenticated;


-- ============================================================================
-- 4. get_friends_leaderboard RPC
-- ============================================================================

create or replace function public.get_friends_leaderboard(window_days int default 7)
returns table (
  friend_id uuid,
  username text,
  sessions_count int,
  volume_kg double precision,
  sets_count int,
  reps_count int,
  streak_days int,
  is_me boolean
)
language plpgsql
stable
security definer
as $$
declare
  caller_id uuid := auth.uid();
  cutoff_ts timestamptz;
begin
  if caller_id is null then
    return;
  end if;

  -- Calculate cutoff timestamp
  if window_days > 0 then
    cutoff_ts := now() - (window_days || ' days')::interval;
  else
    cutoff_ts := '-infinity'::timestamptz;
  end if;

  return query
  with friend_ids as (
    -- Get all friends of caller
    select f.user_b as fid from public.friends f where f.user_a = caller_id
    union
    select f.user_a as fid from public.friends f where f.user_b = caller_id
    union
    -- Include caller themselves
    select caller_id as fid
  ),
  user_stats as (
    select
      fi.fid as uid,
      coalesce(count(ws.id), 0)::int as sessions_count,
      coalesce(sum(ws.total_volume_kg), 0)::double precision as volume_kg,
      coalesce(sum(ws.total_sets), 0)::int as sets_count,
      coalesce(sum(ws.total_reps), 0)::int as reps_count
    from friend_ids fi
    left join public.workout_sessions ws
      on ws.user_id = fi.fid
      and ws.ended_at is not null
      and ws.deleted_at is null
      and ws.ended_at >= cutoff_ts
    group by fi.fid
  )
  select
    us.uid as friend_id,
    p.username,
    us.sessions_count,
    us.volume_kg,
    us.sets_count,
    us.reps_count,
    public.calculate_streak_days(us.uid) as streak_days,
    (us.uid = caller_id) as is_me
  from user_stats us
  left join public.profiles p on p.id = us.uid
  order by us.volume_kg desc;
end;
$$;

grant execute on function public.get_friends_leaderboard(int) to authenticated;


-- ============================================================================
-- 5. get_friend_compare RPC
-- ============================================================================

create or replace function public.get_friend_compare(friend_uuid uuid, window_days int default 7)
returns table (
  me_sessions int,
  me_volume_kg double precision,
  me_sets int,
  me_reps int,
  me_streak int,
  friend_sessions int,
  friend_volume_kg double precision,
  friend_sets int,
  friend_reps int,
  friend_streak int
)
language plpgsql
stable
security definer
as $$
declare
  caller_id uuid := auth.uid();
  cutoff_ts timestamptz;
  my_sessions int := 0;
  my_volume double precision := 0;
  my_sets int := 0;
  my_reps int := 0;
  my_streak int := 0;
  fr_sessions int := 0;
  fr_volume double precision := 0;
  fr_sets int := 0;
  fr_reps int := 0;
  fr_streak int := 0;
begin
  if caller_id is null then
    return;
  end if;

  -- Check friendship
  if not public.is_friend(caller_id, friend_uuid) then
    return;
  end if;

  -- Calculate cutoff
  if window_days > 0 then
    cutoff_ts := now() - (window_days || ' days')::interval;
  else
    cutoff_ts := '-infinity'::timestamptz;
  end if;

  -- Get my stats
  select
    coalesce(count(*), 0)::int,
    coalesce(sum(total_volume_kg), 0)::double precision,
    coalesce(sum(total_sets), 0)::int,
    coalesce(sum(total_reps), 0)::int
  into my_sessions, my_volume, my_sets, my_reps
  from public.workout_sessions
  where user_id = caller_id
    and ended_at is not null
    and deleted_at is null
    and ended_at >= cutoff_ts;

  my_streak := public.calculate_streak_days(caller_id);

  -- Get friend stats
  select
    coalesce(count(*), 0)::int,
    coalesce(sum(total_volume_kg), 0)::double precision,
    coalesce(sum(total_sets), 0)::int,
    coalesce(sum(total_reps), 0)::int
  into fr_sessions, fr_volume, fr_sets, fr_reps
  from public.workout_sessions
  where user_id = friend_uuid
    and ended_at is not null
    and deleted_at is null
    and ended_at >= cutoff_ts;

  fr_streak := public.calculate_streak_days(friend_uuid);

  return query select
    my_sessions, my_volume, my_sets, my_reps, my_streak,
    fr_sessions, fr_volume, fr_sets, fr_reps, fr_streak;
end;
$$;

grant execute on function public.get_friend_compare(uuid, int) to authenticated;


-- ============================================================================
-- 6. Reload PostgREST schema
-- ============================================================================

notify pgrst, 'reload schema';
