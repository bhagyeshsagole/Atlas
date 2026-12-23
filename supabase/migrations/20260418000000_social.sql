-- ══════════════════════════════════════════════════════════════════
-- Migration: Social Features
-- Run in Supabase SQL Editor
-- ══════════════════════════════════════════════════════════════════

-- ── 1. Usernames (set once, globally unique) ─────────────────────
create table if not exists public.usernames (
    user_id   uuid primary key references public.users(id) on delete cascade,
    username  text unique not null,
    set_at    timestamptz not null default now(),
    constraint username_format check (username ~ '^[a-z0-9_]{3,20}$')
);

alter table public.usernames enable row level security;

create policy "usernames: anyone can read"  on public.usernames for select using (true);
create policy "usernames: own insert"       on public.usernames for insert with check (user_id = auth.uid());
create policy "usernames: own update"       on public.usernames for update using (user_id = auth.uid());

-- ── 2. Friendships ───────────────────────────────────────────────
create table if not exists public.friendships (
    id         uuid primary key default gen_random_uuid(),
    from_user  uuid not null references public.users(id) on delete cascade,
    to_user    uuid not null references public.users(id) on delete cascade,
    status     text not null default 'pending' check (status in ('pending','accepted','declined')),
    created_at timestamptz not null default now(),
    unique (from_user, to_user),
    check (from_user <> to_user)
);

alter table public.friendships enable row level security;

create policy "friendships: participants read" on public.friendships
    for select using (from_user = auth.uid() or to_user = auth.uid());

create policy "friendships: sender insert" on public.friendships
    for insert with check (from_user = auth.uid());

create policy "friendships: recipient update" on public.friendships
    for update using (to_user = auth.uid() or from_user = auth.uid());

create policy "friendships: participant delete" on public.friendships
    for delete using (from_user = auth.uid() or to_user = auth.uid());

create index idx_friendships_from on public.friendships(from_user);
create index idx_friendships_to   on public.friendships(to_user);

-- ── 3. Social shares (workout / template / nutrition) ────────────
create table if not exists public.social_shares (
    id           uuid primary key default gen_random_uuid(),
    from_user_id uuid not null references public.users(id) on delete cascade,
    to_user_id   uuid not null references public.users(id) on delete cascade,
    share_type   text not null check (share_type in ('workout','template','nutrition')),
    payload      jsonb not null,
    message      text,
    status       text not null default 'pending' check (status in ('pending','accepted','declined')),
    created_at   timestamptz not null default now(),
    responded_at timestamptz,
    check (from_user_id <> to_user_id)
);

alter table public.social_shares enable row level security;

create policy "social_shares: participants read" on public.social_shares
    for select using (from_user_id = auth.uid() or to_user_id = auth.uid());

create policy "social_shares: sender insert" on public.social_shares
    for insert with check (from_user_id = auth.uid());

create policy "social_shares: recipient update" on public.social_shares
    for update using (to_user_id = auth.uid());

create index idx_social_shares_to   on public.social_shares(to_user_id, status);
create index idx_social_shares_from on public.social_shares(from_user_id);

-- ── 4. Allow friends to read each other's data ───────────────────

-- Helper: returns true if two users are accepted friends
create or replace function public.are_friends(uid1 uuid, uid2 uuid)
returns boolean language sql security definer stable as $$
    select exists (
        select 1 from public.friendships
        where status = 'accepted'
          and ((from_user = uid1 and to_user = uid2)
            or (from_user = uid2 and to_user = uid1))
    );
$$;

-- Workouts: friends can read
create policy "workouts: friends read" on public.workouts
    for select using (
        user_id = auth.uid()
        or public.are_friends(auth.uid(), user_id)
    );

-- Workout sets: friends can read (via workout ownership)
create policy "workout_sets: friends read" on public.workout_sets
    for select using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id
              and (w.user_id = auth.uid() or public.are_friends(auth.uid(), w.user_id))
        )
    );

-- Run details: friends can read
create policy "run_details: friends read" on public.run_details
    for select using (
        exists (
            select 1 from public.workouts w
            where w.id = workout_id
              and (w.user_id = auth.uid() or public.are_friends(auth.uid(), w.user_id))
        )
    );

-- Food logs: friends can read
create policy "food_logs: friends read" on public.food_logs
    for select using (
        user_id = auth.uid()
        or public.are_friends(auth.uid(), user_id)
    );

-- Health metrics: friends can read
create policy "health_metrics: friends read" on public.health_metrics
    for select using (
        user_id = auth.uid()
        or public.are_friends(auth.uid(), user_id)
    );

-- Users: friends can read basic profile info
create policy "users: friends read" on public.users
    for select using (
        id = auth.uid()
        or public.are_friends(auth.uid(), id)
    );

-- ── 5. Username read for profiles table (if exists) ──────────────
-- Allow anyone to read profiles for friend search
do $$ begin
    if exists (
        select 1 from information_schema.tables
        where table_schema = 'public' and table_name = 'profiles'
    ) then
        execute 'create policy "profiles: public read" on public.profiles
            for select using (true)';
    end if;
exception when duplicate_object then null;
end $$;
