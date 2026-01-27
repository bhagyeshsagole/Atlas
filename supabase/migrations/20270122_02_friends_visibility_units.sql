-- Migration: Friends visibility fixes, leaderboard metrics, and per-session unit snapshots
-- Date: 2027-01-22
-- Goals:
--  1) Ensure accepted requests create canonical edges in public.friends and removals clean up.
--  2) Refresh friend_summaries and RPCs to include streak + volume normalization (kg-equivalent).
--  3) Add per-session/per-set unit snapshots without rewriting old rows.

-- ============================================================================
-- 1. Units: add per-session + per-set unit snapshots (no backfill)
-- ============================================================================

alter table public.workout_sessions
  add column if not exists weight_unit text not null default 'kg',
  add column if not exists volume_value numeric null;

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'workout_sessions_weight_unit_check') then
    alter table public.workout_sessions
      add constraint workout_sessions_weight_unit_check
      check (weight_unit in ('kg','lb'));
  end if;
end$$;

alter table public.session_sets
  add column if not exists weight_unit text not null default 'kg';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'session_sets_weight_unit_check') then
    alter table public.session_sets
      add constraint session_sets_weight_unit_check
      check (weight_unit in ('kg','lb'));
  end if;
end$$;

alter table public.set_logs
  add column if not exists weight_unit text not null default 'kg';

do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'set_logs_weight_unit_check') then
    alter table public.set_logs
      add constraint set_logs_weight_unit_check
      check (weight_unit in ('kg','lb'));
  end if;
end$$;

-- ============================================================================
-- 2. Friendship helpers: canonical edge + visibility
-- ============================================================================

create or replace function public.is_friend(user1 uuid, user2 uuid)
returns boolean
language sql
stable
security definer
as $$
  select exists (
    select 1 from public.friends f
    where f.user_a = least(user1, user2)
      and f.user_b = greatest(user1, user2)
  );
$$;

grant execute on function public.is_friend(uuid, uuid) to authenticated;

-- Respond to a friend request (accept/decline). Caller must be to_user.
create or replace function public.respond_friend_request(request_id uuid, decision text)
returns public.friend_requests
language plpgsql
security definer
set search_path = public
as $$
declare
  responder_id uuid := auth.uid();
  normalized_decision text;
  req public.friend_requests%rowtype;
  edge_a uuid;
  edge_b uuid;
begin
  if responder_id is null then
    raise exception 'auth.uid() is required';
  end if;

  normalized_decision := lower(trim(decision));
  if normalized_decision not in ('accepted','declined') then
    raise exception 'Decision must be accepted or declined';
  end if;

  select * into req
  from public.friend_requests fr
  where fr.id = request_id
  for update;

  if not found then
    raise exception 'Friend request not found';
  end if;
  if req.to_user <> responder_id then
    raise exception 'Only the recipient may respond to this request';
  end if;
  if req.status <> 'pending' then
    raise exception 'This request has already been handled';
  end if;

  edge_a := least(req.from_user, req.to_user);
  edge_b := greatest(req.from_user, req.to_user);

  update public.friend_requests fr
  set status = normalized_decision
  where fr.id = request_id;

  if normalized_decision = 'accepted' then
    insert into public.friends (user_a, user_b, created_at)
    values (edge_a, edge_b, now())
    on conflict (user_a, user_b) do nothing;

    -- Clean up any duplicate pending requests between the pair.
    update public.friend_requests fr
    set status = 'declined'
    where least(fr.from_user, fr.to_user) = edge_a
      and greatest(fr.from_user, fr.to_user) = edge_b
      and fr.status = 'pending';
  end if;

  return query
  select fr.* from public.friend_requests fr where fr.id = request_id;
end;
$$;

revoke all on function public.respond_friend_request(uuid, text) from public;
grant execute on function public.respond_friend_request(uuid, text) to authenticated;

-- Remove friend (both directions) and close any pending requests between the pair.
create or replace function public.remove_friend(friend_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  requester uuid := auth.uid();
  a uuid;
  b uuid;
begin
  if requester is null then
    raise exception 'auth.uid() is required';
  end if;

  a := least(requester, friend_id);
  b := greatest(requester, friend_id);

  delete from public.friends f
  where f.user_a = a and f.user_b = b;

  update public.friend_requests fr
  set status = 'declined'
  where least(fr.from_user, fr.to_user) = a
    and greatest(fr.from_user, fr.to_user) = b
    and fr.status = 'pending';
end;
$$;

revoke all on function public.remove_friend(uuid) from public;
grant execute on function public.remove_friend(uuid) to authenticated;

-- ============================================================================
-- 3. Friend summaries view (viewer scoped, kg-normalized volume)
-- ============================================================================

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
    count(*) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null) as workouts_7d,
    coalesce(sum(
      case
        when ws.volume_value is not null then
          case when ws.weight_unit = 'lb' then ws.volume_value * 0.45359237 else ws.volume_value end
        else coalesce(ws.total_volume_kg, 0)
      end
    ) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null), 0) as volume_7d_kg,
    coalesce(sum(ws.total_sets) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null), 0) as sets_7d,
    coalesce(sum(ws.total_reps) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null), 0) as reps_7d
  from public.workout_sessions ws
  where ws.ended_at is not null
    and ws.deleted_at is null
  group by ws.user_id
)
select
  e.viewer_id,
  e.friend_id,
  p.username,
  a.last_workout_at,
  coalesce(a.workouts_7d, 0) as workouts_7d,
  coalesce(a.volume_7d_kg, 0) as volume_7d_kg,
  coalesce(a.sets_7d, 0) as sets_7d,
  coalesce(a.reps_7d, 0) as reps_7d,
  coalesce(public.calculate_streak_days(e.friend_id), 0) as streak_days
from edges e
left join public.profiles p on p.id = e.friend_id
left join activity a on a.user_id = e.friend_id;

grant select on public.friend_summaries to authenticated;

-- ============================================================================
-- 4. Leaderboard + compare RPCs (kg-normalized)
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

  if window_days > 0 then
    cutoff_ts := now() - (window_days || ' days')::interval;
  else
    cutoff_ts := '-infinity'::timestamptz;
  end if;

  return query
  with friend_ids as (
    select f.user_b as fid from public.friends f where f.user_a = caller_id
    union
    select f.user_a as fid from public.friends f where f.user_b = caller_id
    union
    select caller_id as fid
  ),
  user_stats as (
    select
      fi.fid as uid,
      coalesce(count(ws.id), 0)::int as sessions_count,
      coalesce(sum(
        case
          when ws.volume_value is not null then
            case when ws.weight_unit = 'lb' then ws.volume_value * 0.45359237 else ws.volume_value end
          else coalesce(ws.total_volume_kg, 0)
        end
      ), 0)::double precision as volume_kg,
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
  order by
    case when $1 is null or $1 = 7 then us.volume_kg end desc nulls last,
    us.sessions_count desc,
    us.reps_count desc;
end;
$$;

grant execute on function public.get_friends_leaderboard(int) to authenticated;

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
begin
  if caller_id is null then
    return;
  end if;

  if not public.is_friend(caller_id, friend_uuid) then
    return;
  end if;

  if window_days > 0 then
    cutoff_ts := now() - (window_days || ' days')::interval;
  else
    cutoff_ts := '-infinity'::timestamptz;
  end if;

  return query
  with stats as (
    select
      ws.user_id,
      coalesce(count(ws.id), 0)::int as sessions,
      coalesce(sum(
        case
          when ws.volume_value is not null then
            case when ws.weight_unit = 'lb' then ws.volume_value * 0.45359237 else ws.volume_value end
          else coalesce(ws.total_volume_kg, 0)
        end
      ), 0)::double precision as volume_kg,
      coalesce(sum(ws.total_sets), 0)::int as sets,
      coalesce(sum(ws.total_reps), 0)::int as reps
    from public.workout_sessions ws
    where ws.deleted_at is null
      and ws.ended_at is not null
      and ws.ended_at >= cutoff_ts
      and ws.user_id in (caller_id, friend_uuid)
    group by ws.user_id
  )
  select
    coalesce(s1.sessions, 0) as me_sessions,
    coalesce(s1.volume_kg, 0) as me_volume_kg,
    coalesce(s1.sets, 0) as me_sets,
    coalesce(s1.reps, 0) as me_reps,
    public.calculate_streak_days(caller_id) as me_streak,
    coalesce(s2.sessions, 0) as friend_sessions,
    coalesce(s2.volume_kg, 0) as friend_volume_kg,
    coalesce(s2.sets, 0) as friend_sets,
    coalesce(s2.reps, 0) as friend_reps,
    public.calculate_streak_days(friend_uuid) as friend_streak
  from stats s1
  full join stats s2 on s2.user_id = friend_uuid
  where s1.user_id = caller_id or s1.user_id is null;
end;
$$;

grant execute on function public.get_friend_compare(uuid, int) to authenticated;

-- ============================================================================
-- 5. Schema reload
-- ============================================================================

notify pgrst, 'reload schema';
