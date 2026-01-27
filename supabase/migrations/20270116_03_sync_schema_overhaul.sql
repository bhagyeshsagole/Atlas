-- Atlas sync + friends + settings additive schema updates (no drops).
-- Covers profiles fields, routines ordering, routine groups, settings sync,
-- canonical friends graph + RPCs, and friend-readable history policies.

-- 1) Profiles: add fields expected by the app and relax username nullability.
alter table if exists public.profiles
  add column if not exists email text,
  add column if not exists username text,
  add column if not exists height_cm numeric,
  add column if not exists weight_kg numeric,
  add column if not exists workouts_per_week integer,
  add column if not exists training_goal text,
  add column if not exists experience_level text,
  add column if not exists limitations text,
  add column if not exists onboarding_completed boolean default false;

-- Allow username/email to be optional; unique constraints stay additive via indexes.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
      and column_name = 'username' and is_nullable = 'NO'
  ) then
    alter table public.profiles alter column username drop not null;
  end if;
end$$;

create index if not exists idx_profiles_username_unique_lower
  on public.profiles (lower(username))
  where username is not null;

create index if not exists idx_profiles_email_unique_lower
  on public.profiles (lower(email))
  where email is not null;

update public.profiles
set onboarding_completed = coalesce(onboarding_completed, false);

-- 2) Routines ordering + groups
alter table if exists public.routines
  add column if not exists sort_index int,
  add column if not exists group_id text,
  add column if not exists is_deleted boolean not null default false;

-- Routine exercises: include routine_local_id + deleted_at for merges.
alter table if exists public.routine_exercises
  add column if not exists routine_local_id text,
  add column if not exists deleted_at timestamptz null,
  add column if not exists sort_index int;

create index if not exists idx_routine_exercises_user_routine_local
  on public.routine_exercises(user_id, routine_local_id);

-- Routine groups (user-level labels + hide flags)
create table if not exists public.routine_groups (
  user_id uuid not null references auth.users(id) on delete cascade,
  group_id text not null,
  display_name text,
  hidden boolean not null default false,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  constraint routine_groups_pk primary key (user_id, group_id)
);

alter table public.routine_groups enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies where schemaname='public' and tablename='routine_groups' and policyname='routine_groups_owner_all'
  ) then
    create policy routine_groups_owner_all on public.routine_groups
      for all
      using (user_id = auth.uid())
      with check (user_id = auth.uid());
  end if;
end$$;

drop trigger if exists trg_routine_groups_updated_at on public.routine_groups;
create trigger trg_routine_groups_updated_at
before update on public.routine_groups
for each row execute function public.set_updated_at();

-- 3) User settings sync (AppStorage bridge)
create table if not exists public.user_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  weight_unit text,
  pinned_exercises jsonb,
  stats_show_minimums boolean,
  stats_show_muscles boolean,
  stats_show_sections boolean,
  stats_show_alerts boolean,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

alter table public.user_settings enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies where schemaname='public' and tablename='user_settings' and policyname='user_settings_owner_all'
  ) then
    create policy user_settings_owner_all on public.user_settings
      for all
      using (user_id = auth.uid())
      with check (user_id = auth.uid());
  end if;
end$$;

drop trigger if exists trg_user_settings_updated_at on public.user_settings;
create trigger trg_user_settings_updated_at
before update on public.user_settings
for each row execute function public.set_updated_at();

-- 4) Canonical friends graph (requests + edges)
create table if not exists public.friend_requests (
  id uuid primary key default gen_random_uuid(),
  from_user uuid not null references public.profiles(id) on delete cascade,
  to_user uuid not null references public.profiles(id) on delete cascade,
  status text not null check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  constraint friend_requests_no_self check (from_user <> to_user)
);

create unique index if not exists friend_requests_pending_unique
  on public.friend_requests (least(from_user, to_user), greatest(from_user, to_user))
  where status = 'pending';

create index if not exists friend_requests_from_user_idx on public.friend_requests(from_user);
create index if not exists friend_requests_to_user_idx on public.friend_requests(to_user);

alter table public.friend_requests enable row level security;
alter table public.friend_requests force row level security;

do $$
begin
  if not exists (select 1 from pg_policies where policyname='friend_requests_select_own' and tablename='friend_requests') then
    create policy friend_requests_select_own on public.friend_requests
      for select using (auth.uid() in (from_user, to_user));
  end if;
  if not exists (select 1 from pg_policies where policyname='friend_requests_insert_sender_pending' and tablename='friend_requests') then
    create policy friend_requests_insert_sender_pending on public.friend_requests
      for insert with check (from_user = auth.uid() and status = 'pending');
  end if;
  if not exists (select 1 from pg_policies where policyname='friend_requests_update_receiver_response' and tablename='friend_requests') then
    create policy friend_requests_update_receiver_response on public.friend_requests
      for update using (to_user = auth.uid() and status = 'pending')
      with check (to_user = auth.uid() and status in ('accepted','declined'));
  end if;
  if not exists (select 1 from pg_policies where policyname='friend_requests_delete_own' and tablename='friend_requests') then
    create policy friend_requests_delete_own on public.friend_requests
      for delete using (auth.uid() in (from_user, to_user));
  end if;
end$$;

create table if not exists public.friends (
  user_a uuid not null references public.profiles(id) on delete cascade,
  user_b uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  constraint friends_no_self check (user_a <> user_b),
  constraint friends_canonical_order check (user_a < user_b),
  constraint friends_unique_pair primary key (user_a, user_b)
);

alter table public.friends enable row level security;
alter table public.friends force row level security;

do $$
begin
  if not exists (select 1 from pg_policies where policyname='friends_select_own' and tablename='friends') then
    create policy friends_select_own on public.friends
      for select using (auth.uid() in (user_a, user_b));
  end if;
end$$;

-- Helper to test friendship
create or replace function public.are_friends(a uuid, b uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.friends f
    where f.user_a = least(a,b)
      and f.user_b = greatest(a,b)
  );
$$;

revoke all on function public.are_friends(uuid,uuid) from public;
grant execute on function public.are_friends(uuid,uuid) to authenticated;

-- Profile lookup RPC scoped to friends/requests
create or replace function public.profiles_public_lookup(user_ids uuid[])
returns table (id uuid, email text, username text)
language plpgsql
security definer
set search_path = public
as $$
declare
  requester uuid := auth.uid();
  id_count int;
begin
  if requester is null then
    return;
  end if;

  id_count := coalesce(array_length(user_ids, 1), 0);
  if id_count = 0 then return; end if;
  if id_count > 50 then
    raise exception 'Too many ids (max 50)';
  end if;

  return query
  with targets as (
    select unnest(user_ids) as id
  ),
  allowed as (
    select t.id
    from targets t
    where t.id is not null
      and (
        public.are_friends(requester, t.id)
        or exists (
          select 1 from public.friend_requests fr
          where (fr.from_user = requester and fr.to_user = t.id)
             or (fr.to_user = requester and fr.from_user = t.id)
        )
      )
  )
  select p.id, p.email, p.username
  from public.profiles p
  join allowed a on a.id = p.id;
end;
$$;

revoke all on function public.profiles_public_lookup(uuid[]) from public;
grant execute on function public.profiles_public_lookup(uuid[]) to authenticated;

-- Send friend request by email
create or replace function public.send_friend_request(to_email text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  normalized_email text;
  recipient_id uuid;
  requester_id uuid := auth.uid();
  existing_pending boolean;
  already_friends boolean;
  new_request_id uuid;
begin
  if requester_id is null then
    raise exception 'auth.uid() is required';
  end if;

  normalized_email := lower(trim(to_email));
  if normalized_email is null or normalized_email = '' then
    raise exception 'Email is required';
  end if;

  select p.id into recipient_id
  from public.profiles p
  where p.email = normalized_email
  limit 1;

  if recipient_id is null then
    raise exception 'No profile found for that email';
  end if;

  if recipient_id = requester_id then
    raise exception 'Cannot send a request to yourself';
  end if;

  select exists (
    select 1
    from public.friend_requests fr
    where least(fr.from_user, fr.to_user) = least(requester_id, recipient_id)
      and greatest(fr.from_user, fr.to_user) = greatest(requester_id, recipient_id)
      and fr.status = 'pending'
  ) into existing_pending;

  select exists (
    select 1 from public.friends f
    where f.user_a = least(requester_id, recipient_id)
      and f.user_b = greatest(requester_id, recipient_id)
  ) into already_friends;

  if existing_pending then
    raise exception 'A pending request already exists for this pair';
  end if;
  if already_friends then
    raise exception 'Users are already friends';
  end if;

  insert into public.friend_requests (from_user, to_user, status)
  values (requester_id, recipient_id, 'pending')
  returning id into new_request_id;

  return new_request_id;
end;
$$;

revoke all on function public.send_friend_request(text) from public;
grant execute on function public.send_friend_request(text) to authenticated;

-- Send friend request by username
create or replace function public.send_friend_request_to_username(to_username text)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  normalized_username text;
  recipient_id uuid;
  requester_id uuid := auth.uid();
  existing_pending boolean;
  already_friends boolean;
  new_request_id uuid;
begin
  normalized_username := lower(trim(to_username));
  if normalized_username is null or normalized_username = '' then
    raise exception 'Username is required';
  end if;

  select p.id into recipient_id
  from public.profiles p
  where lower(p.username) = normalized_username
  limit 1;

  if recipient_id is null then
    raise exception 'No profile found for that username';
  end if;
  if requester_id is null then
    raise exception 'auth.uid() is required';
  end if;
  if recipient_id = requester_id then
    raise exception 'Cannot send a request to yourself';
  end if;

  select exists (
    select 1
    from public.friend_requests fr
    where least(fr.from_user, fr.to_user) = least(requester_id, recipient_id)
      and greatest(fr.from_user, fr.to_user) = greatest(requester_id, recipient_id)
      and fr.status = 'pending'
  ) into existing_pending;

  select exists (
    select 1 from public.friends f
    where f.user_a = least(requester_id, recipient_id)
      and f.user_b = greatest(requester_id, recipient_id)
  ) into already_friends;

  if existing_pending then
    raise exception 'A pending request already exists for this pair';
  end if;
  if already_friends then
    raise exception 'Users are already friends';
  end if;

  insert into public.friend_requests (from_user, to_user, status)
  values (requester_id, recipient_id, 'pending')
  returning id into new_request_id;

  return new_request_id;
end;
$$;

revoke all on function public.send_friend_request_to_username(text) from public;
grant execute on function public.send_friend_request_to_username(text) to authenticated;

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

  update public.friend_requests fr
  set status = normalized_decision
  where fr.id = request_id;

  if normalized_decision = 'accepted' then
    insert into public.friends (user_a, user_b)
    values (least(req.from_user, req.to_user), greatest(req.from_user, req.to_user))
    on conflict do nothing;
  end if;

  return query
  select fr.* from public.friend_requests fr where fr.id = request_id;
end;
$$;

revoke all on function public.respond_friend_request(uuid, text) from public;
grant execute on function public.respond_friend_request(uuid, text) to authenticated;

-- Remove friend (both directions)
create or replace function public.remove_friend(friend_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  requester uuid := auth.uid();
begin
  if requester is null then
    raise exception 'auth.uid() is required';
  end if;

  delete from public.friends f
  where (f.user_a = requester and f.user_b = friend_id)
     or (f.user_b = requester and f.user_a = friend_id);
end;
$$;

revoke all on function public.remove_friend(uuid) from public;
grant execute on function public.remove_friend(uuid) to authenticated;

-- 5) History friend visibility (soft-delete aware)
do $$
begin
  if not exists (select 1 from pg_policies where policyname='ws_select_friend_or_owner' and tablename='workout_sessions') then
    create policy ws_select_friend_or_owner on public.workout_sessions
      for select using (
        (user_id = auth.uid() or public.are_friends(auth.uid(), user_id))
        and (deleted_at is null)
      );
  end if;
end$$;

do $$
begin
  if not exists (select 1 from pg_policies where policyname='se_select_friend_or_owner' and tablename='session_exercises') then
    create policy se_select_friend_or_owner on public.session_exercises
      for select using (
        (user_id = auth.uid() or public.are_friends(auth.uid(), user_id))
        and (deleted_at is null)
      );
  end if;
end$$;

do $$
begin
  if not exists (select 1 from pg_policies where policyname='sl_select_friend_or_owner' and tablename='set_logs') then
    create policy sl_select_friend_or_owner on public.set_logs
      for select using (
        (user_id = auth.uid() or public.are_friends(auth.uid(), user_id))
        and (deleted_at is null)
      );
  end if;
end$$;

-- 6) Friend summaries view (recreate against canonical friends + soft-delete aware)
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

-- 7) Schema cache reload (optional)
-- select pg_notify('pgrst', 'reload schema');
