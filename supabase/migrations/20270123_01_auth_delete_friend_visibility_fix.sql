-- Migration: Fix friend visibility + auth deletion cascades
-- Date: 2027-01-23
-- Goals:
--   - Ensure accepted friend_requests create/keep edges in public.friends (backfill).
--   - Idempotent respond_friend_request + is_friend that rely solely on public.friends.
--   - Minimal friend_summaries view (friend_id, username, last_workout_at, workouts_7d).
--   - Harden auth.users deletions by forcing ON DELETE CASCADE for public FKs.

-- ============================================================================
-- 1) Canonical friends edge: unique index + backfill from accepted requests
-- ============================================================================

create unique index if not exists friends_pair_unique_idx
  on public.friends (least(user_a, user_b), greatest(user_a, user_b));

-- Backfill accepted requests into friends (canonical ordering)
insert into public.friends (user_a, user_b, created_at)
select
  least(fr.from_user, fr.to_user),
  greatest(fr.from_user, fr.to_user),
  coalesce(fr.created_at, now())
from public.friend_requests fr
where fr.status = 'accepted'
on conflict (user_a, user_b) do nothing;

-- ============================================================================
-- 2) Friendship helpers (is_friend + respond_friend_request)
-- ============================================================================

create or replace function public.is_friend(user1 uuid, user2 uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.friends f
    where f.user_a = least(user1, user2)
      and f.user_b = greatest(user1, user2)
  );
$$;

grant execute on function public.is_friend(uuid, uuid) to authenticated;

-- Respond to a friend request (accept/decline). Caller must be recipient.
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

  edge_a := least(req.from_user, req.to_user);
  edge_b := greatest(req.from_user, req.to_user);

  -- Idempotent: if already handled with same decision, just return current row.
  if req.status <> 'pending' then
    if req.status = normalized_decision then
      return query select fr.* from public.friend_requests fr where fr.id = request_id;
    else
      raise exception 'This request has already been handled';
    end if;
  end if;

  update public.friend_requests fr
  set status = normalized_decision
  where fr.id = request_id;

  if normalized_decision = 'accepted' then
    insert into public.friends (user_a, user_b, created_at)
    values (edge_a, edge_b, coalesce(req.created_at, now()))
    on conflict do nothing;
  else
    -- Decline: ensure no dangling edge exists for this pair.
    delete from public.friends f
    where f.user_a = edge_a and f.user_b = edge_b;
  end if;

  return query
  select fr.* from public.friend_requests fr where fr.id = request_id;
end;
$$;

revoke all on function public.respond_friend_request(uuid, text) from public;
grant execute on function public.respond_friend_request(uuid, text) to authenticated;

-- ============================================================================
-- 3) Minimal friend_summaries view (viewer scoped)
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
    count(*) filter (where ws.ended_at >= now() - interval '7 days' and ws.deleted_at is null) as workouts_7d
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
  coalesce(a.workouts_7d, 0) as workouts_7d
from edges e
left join public.profiles p on p.id = e.friend_id
left join activity a on a.user_id = e.friend_id;

grant select on public.friend_summaries to authenticated;

-- ============================================================================
-- 4) Auth deletion hardening: force ON DELETE CASCADE for public FKs -> auth.users
-- ============================================================================

do $$
declare
  rec record;
begin
  for rec in
    select
      c.conname,
      c.conrelid::regclass as relname,
      string_agg(quote_ident(att.attname), ', ' order by k.ord) as cols
    from pg_constraint c
    join pg_namespace n on n.oid = c.connamespace
    join unnest(c.conkey) with ordinality as k(attnum, ord) on true
    join pg_attribute att on att.attrelid = c.conrelid and att.attnum = k.attnum
    where c.contype = 'f'
      and c.confrelid = 'auth.users'::regclass
      and n.nspname = 'public'
    group by c.conname, c.conrelid
  loop
    execute format('alter table %s drop constraint %I', rec.relname, rec.conname);
    execute format('alter table %s add constraint %I foreign key (%s) references auth.users(id) on delete cascade', rec.relname, rec.conname, rec.cols);
  end loop;
end$$;

-- ============================================================================
-- 5) Schema cache reload
-- ============================================================================

notify pgrst, 'reload schema';
