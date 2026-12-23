-- Blocks, reports, challenges, climbing invites, reactions, nudges and stories between friends.

-- 1. Blocks and reports -------------------------------------------------------------
create table if not exists public.blocked_people (
    blocker_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    blocked_id uuid not null references auth.users(id) on delete cascade,
    created_at timestamptz not null default now(),
    primary key (blocker_id, blocked_id),
    check (blocker_id <> blocked_id)
);
alter table public.blocked_people enable row level security;
revoke all on public.blocked_people from anon, authenticated;
grant select, insert, delete on public.blocked_people to authenticated;
drop policy if exists "blocked_people: own" on public.blocked_people;
create policy "blocked_people: own" on public.blocked_people for all to authenticated
    using (blocker_id = (select auth.uid())) with check (blocker_id = (select auth.uid()));

-- A block ends the friendship, which closes its grants too.
create or replace function public.end_friendship_on_block()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    delete from public.friendships
    where (from_user = new.blocker_id and to_user = new.blocked_id) or (from_user = new.blocked_id and to_user = new.blocker_id);
    return new;
end $$;
drop trigger if exists trg_end_friendship_on_block on public.blocked_people;
create trigger trg_end_friendship_on_block after insert on public.blocked_people
    for each row execute function public.end_friendship_on_block();

-- True in both directions, and it doesn't tell the caller who blocked whom.
create or replace function public.is_blocked(person uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select from public.blocked_people
        where (blocker_id = auth.uid() and blocked_id = person) or (blocker_id = person and blocked_id = auth.uid()));
$$;

drop policy if exists "friendships: not blocked" on public.friendships;
create policy "friendships: not blocked" on public.friendships as restrictive for insert to authenticated
    with check (not public.is_blocked(to_user));

create table if not exists public.content_reports (
    id uuid primary key default gen_random_uuid(),
    reporter_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    subject_id uuid not null references auth.users(id) on delete cascade,
    kind text not null check (kind in ('story', 'comment', 'message', 'challenge', 'invite', 'profile')),
    item_id uuid,
    reason text not null check (reason in ('spam', 'harassment', 'inappropriate', 'other')),
    note text check (char_length(note) <= 1000),
    created_at timestamptz not null default now()
);
create index if not exists content_reports_created_idx on public.content_reports (created_at desc);
alter table public.content_reports enable row level security;
revoke all on public.content_reports from anon, authenticated;
grant insert on public.content_reports to authenticated;
drop policy if exists "content_reports: send" on public.content_reports;
create policy "content_reports: send" on public.content_reports for insert to authenticated
    with check (reporter_id = (select auth.uid()));

-- 2. Challenges ---------------------------------------------------------------------
create table if not exists public.challenges (
    id uuid primary key,
    creator_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    title text not null check (char_length(trim(title)) between 1 and 80),
    metric text not null check (metric in ('sessions', 'trainingDays', 'minutes', 'shareOfUsualWeek')),
    goal double precision check (goal > 0),
    zone text not null default 'UTC' check (char_length(zone) <= 64),
    starts_at timestamptz not null,
    ends_at timestamptz not null,
    created_at timestamptz not null default now(),
    check (ends_at > starts_at and ends_at <= starts_at + interval '92 days')
);
create table if not exists public.challenge_members (
    challenge_id uuid not null references public.challenges(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    status text not null default 'invited' check (status in ('invited', 'joined', 'left')),
    invited_at timestamptz not null default now(),
    primary key (challenge_id, user_id)
);
create index if not exists challenge_members_user_idx on public.challenge_members (user_id, status);

-- Policies on two tables that ask about each other would loop, so the question lives in a function.
create or replace function public.in_challenge(challenge uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select from public.challenge_members where challenge_id = challenge and user_id = auth.uid() and status <> 'left')
        or exists (select from public.challenges where id = challenge and creator_id = auth.uid());
$$;
create or replace function public.owns_challenge(challenge uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select from public.challenges where id = challenge and creator_id = auth.uid());
$$;

alter table public.challenges enable row level security;
alter table public.challenge_members enable row level security;
revoke all on public.challenges, public.challenge_members from anon, authenticated;
grant select, insert, delete on public.challenges, public.challenge_members to authenticated;
grant update (status) on public.challenge_members to authenticated;

drop policy if exists "challenges: members read" on public.challenges;
create policy "challenges: members read" on public.challenges for select to authenticated using (creator_id = (select auth.uid()) or public.in_challenge(id));
drop policy if exists "challenges: create" on public.challenges;
create policy "challenges: create" on public.challenges for insert to authenticated with check (creator_id = (select auth.uid()));
drop policy if exists "challenges: remove" on public.challenges;
create policy "challenges: remove" on public.challenges for delete to authenticated using (creator_id = (select auth.uid()));

drop policy if exists "challenge_members: read" on public.challenge_members;
create policy "challenge_members: read" on public.challenge_members for select to authenticated using (user_id = (select auth.uid()) or public.in_challenge(challenge_id));
drop policy if exists "challenge_members: invite" on public.challenge_members;
create policy "challenge_members: invite" on public.challenge_members for insert to authenticated
    with check (public.owns_challenge(challenge_id) and (
        (user_id = (select auth.uid()) and status = 'joined') or (status = 'invited' and public.are_friends((select auth.uid()), user_id))));
drop policy if exists "challenge_members: answer" on public.challenge_members;
create policy "challenge_members: answer" on public.challenge_members for update to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and status in ('joined', 'left'));
drop policy if exists "challenge_members: remove" on public.challenge_members;
create policy "challenge_members: remove" on public.challenge_members for delete to authenticated
    using (user_id = (select auth.uid()) or public.owns_challenge(challenge_id));

-- Results come from the logged workouts, so nobody can send in a number.
-- Joining shares this one total with the other members and nothing else.
create or replace function public.challenge_board(challenge uuid)
returns table (user_id uuid, value double precision)
language plpgsql stable security definer set search_path = public as $$
declare c public.challenges;
begin
    select * into c from public.challenges where id = challenge;
    -- An invitation shows who takes part. Results open only after joining.
    if c.id is null or not exists (select from public.challenge_members m where m.challenge_id = challenge and m.user_id = auth.uid() and m.status = 'joined') then
        raise insufficient_privilege using message = 'This challenge is private';
    end if;
    return query
    select m.user_id, case c.metric
        when 'sessions' then (select count(*)::double precision from public.workouts w where w.user_id = m.user_id and w.started_at >= c.starts_at and w.started_at < c.ends_at)
        when 'trainingDays' then (select count(distinct (w.started_at at time zone c.zone)::date)::double precision from public.workouts w where w.user_id = m.user_id and w.started_at >= c.starts_at and w.started_at < c.ends_at)
        when 'minutes' then (select round(coalesce(sum(w.duration_seconds), 0) / 60.0)::double precision from public.workouts w where w.user_id = m.user_id and w.started_at >= c.starts_at and w.started_at < c.ends_at)
        else (
            -- Compared with the four weeks before the start. Null for someone without training then.
            select sum(w.duration_seconds) filter (where w.started_at >= c.starts_at)
                / nullif(sum(w.duration_seconds) filter (where w.started_at < c.starts_at) / 28.0 * extract(epoch from (c.ends_at - c.starts_at)) / 86400, 0)
            from public.workouts w where w.user_id = m.user_id and w.started_at >= c.starts_at - interval '28 days' and w.started_at < c.ends_at)::double precision
        end
    from public.challenge_members m where m.challenge_id = challenge and m.status = 'joined';
end $$;

-- 3. Climbing invites ---------------------------------------------------------------
create table if not exists public.session_invites (
    id uuid primary key,
    host_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    guest_id uuid not null references auth.users(id) on delete cascade,
    discipline text not null check (discipline in ('lifting', 'bouldering', 'ropeClimbing', 'running', 'swimming', 'cycling', 'triathlon')),
    place text check (char_length(place) <= 120),
    note text check (char_length(note) <= 500),
    starts_at timestamptz not null,
    status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'canceled')),
    created_at timestamptz not null default now(),
    unique (host_id, guest_id, starts_at)
);
create index if not exists session_invites_guest_idx on public.session_invites (guest_id, starts_at);
alter table public.session_invites enable row level security;
revoke all on public.session_invites from anon, authenticated;
grant select, insert, delete on public.session_invites to authenticated;
grant update (status) on public.session_invites to authenticated;
drop policy if exists "session_invites: read" on public.session_invites;
create policy "session_invites: read" on public.session_invites for select to authenticated using ((select auth.uid()) in (host_id, guest_id));
drop policy if exists "session_invites: send" on public.session_invites;
create policy "session_invites: send" on public.session_invites for insert to authenticated
    with check (host_id = (select auth.uid()) and status = 'pending' and starts_at > now() - interval '1 hour' and public.are_friends((select auth.uid()), guest_id));
drop policy if exists "session_invites: answer" on public.session_invites;
create policy "session_invites: answer" on public.session_invites for update to authenticated
    using (guest_id = (select auth.uid()) and status in ('pending', 'accepted')) with check (guest_id = (select auth.uid()) and status in ('accepted', 'declined'));
drop policy if exists "session_invites: cancel" on public.session_invites;
create policy "session_invites: cancel" on public.session_invites for update to authenticated
    using (host_id = (select auth.uid())) with check (host_id = (select auth.uid()) and status = 'canceled');
drop policy if exists "session_invites: remove" on public.session_invites;
create policy "session_invites: remove" on public.session_invites for delete to authenticated using (host_id = (select auth.uid()));

-- 4. Stories ------------------------------------------------------------------------
-- A picture the athlete chose to post. It is never made from their data without them.
create table if not exists public.stories (
    id uuid primary key,
    user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    -- The file sits in the folder of its owner in the private bucket "stories".
    image_path text not null check (char_length(image_path) <= 200),
    caption text check (char_length(caption) <= 300),
    discipline text check (discipline in ('lifting', 'bouldering', 'ropeClimbing', 'running', 'swimming', 'cycling', 'triathlon')),
    created_at timestamptz not null default now(),
    expires_at timestamptz not null default now() + interval '24 hours',
    check (image_path like lower(user_id::text) || '/%' and image_path not like '%..%'),
    check (expires_at > created_at and expires_at <= created_at + interval '7 days')
);
create index if not exists stories_recent_idx on public.stories (user_id, expires_at desc);
alter table public.stories enable row level security;
revoke all on public.stories from anon, authenticated;
grant select, insert, delete on public.stories to authenticated;

-- Reading goes through a function, so storage and the table follow the same rule.
create or replace function public.may_view_story(story uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (select from public.stories s where s.id = story and (s.user_id = auth.uid()
        or (s.expires_at > now() and public.are_friends(auth.uid(), s.user_id) and not public.is_blocked(s.user_id))));
$$;
drop policy if exists "stories: read" on public.stories;
create policy "stories: read" on public.stories for select to authenticated using (user_id = (select auth.uid()) or public.may_view_story(id));
drop policy if exists "stories: post" on public.stories;
create policy "stories: post" on public.stories for insert to authenticated with check (user_id = (select auth.uid()));
drop policy if exists "stories: remove" on public.stories;
create policy "stories: remove" on public.stories for delete to authenticated using (user_id = (select auth.uid()));

-- Hosted projects have the storage schema. The local test database doesn't.
do $$ begin
    if to_regclass('storage.buckets') is null then return; end if;
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
    values ('stories', 'stories', false, 10485760, array['image/png', 'image/jpeg', 'image/heic'])
    on conflict (id) do nothing;
    execute 'drop policy if exists "stories: owner writes" on storage.objects';
    execute 'create policy "stories: owner writes" on storage.objects for insert to authenticated
        with check (bucket_id = ''stories'' and (storage.foldername(name))[1] = lower((select auth.uid())::text))';
    execute 'drop policy if exists "stories: owner deletes" on storage.objects';
    execute 'create policy "stories: owner deletes" on storage.objects for delete to authenticated
        using (bucket_id = ''stories'' and (storage.foldername(name))[1] = lower((select auth.uid())::text))';
    execute 'drop policy if exists "stories: viewers read" on storage.objects';
    execute 'create policy "stories: viewers read" on storage.objects for select to authenticated
        using (bucket_id = ''stories'' and exists (select from public.stories s where s.image_path = name and public.may_view_story(s.id)))';
end $$;

-- 5. Reactions ----------------------------------------------------------------------
create table if not exists public.reactions (
    user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    item_kind text not null check (item_kind in ('workout', 'story')),
    item_id uuid not null,
    kind text not null check (kind in ('strong', 'fire', 'clap', 'wow')),
    created_at timestamptz not null default now(),
    primary key (user_id, item_kind, item_id)
);
create index if not exists reactions_item_idx on public.reactions (item_id);

create or replace function public.may_react(kind text, item uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select case kind
        when 'story' then public.may_view_story(item)
        when 'workout' then exists (select from public.workouts w where w.id = item and (w.user_id = auth.uid() or public.may_view(w.user_id, 'workouts')
            or (public.are_friends(auth.uid(), w.user_id) and public.mutually_shares(w.user_id, 'workouts'))))
        else false end;
$$;
alter table public.reactions enable row level security;
revoke all on public.reactions from anon, authenticated;
grant select, insert, delete on public.reactions to authenticated;
-- Changing a reaction sends the whole row again. The policy below keeps it on the athlete's own rows.
grant update (user_id, item_kind, item_id, kind) on public.reactions to authenticated;
drop policy if exists "reactions: read" on public.reactions;
create policy "reactions: read" on public.reactions for select to authenticated using (user_id = (select auth.uid()) or public.may_react(item_kind, item_id));
drop policy if exists "reactions: give" on public.reactions;
create policy "reactions: give" on public.reactions for insert to authenticated with check (user_id = (select auth.uid()) and public.may_react(item_kind, item_id));
drop policy if exists "reactions: change" on public.reactions;
create policy "reactions: change" on public.reactions for update to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()) and public.may_react(item_kind, item_id));
drop policy if exists "reactions: take back" on public.reactions;
create policy "reactions: take back" on public.reactions for delete to authenticated using (user_id = (select auth.uid()));

-- 6. Nudges -------------------------------------------------------------------------
create table if not exists public.nudges (
    id uuid primary key default gen_random_uuid(),
    from_user uuid not null references auth.users(id) on delete cascade,
    to_user uuid not null references auth.users(id) on delete cascade,
    kind text not null check (kind in ('train', 'climb', 'run', 'rest')),
    created_at timestamptz not null default now()
);
create index if not exists nudges_to_idx on public.nudges (to_user, created_at desc);
create index if not exists nudges_from_idx on public.nudges (from_user, created_at desc);
alter table public.nudges enable row level security;
revoke all on public.nudges from anon, authenticated;
grant select, delete on public.nudges to authenticated;
drop policy if exists "nudges: read" on public.nudges;
create policy "nudges: read" on public.nudges for select to authenticated using ((select auth.uid()) in (from_user, to_user));
drop policy if exists "nudges: clear" on public.nudges;
create policy "nudges: clear" on public.nudges for delete to authenticated using (to_user = (select auth.uid()));

-- One a day to each friend and ten a day in all. A lock stops two calls from passing together.
create or replace function public.send_nudge(friend uuid, what text)
returns boolean language plpgsql security definer set search_path = public as $$
begin
    if auth.uid() is null or not public.are_friends(auth.uid(), friend) or public.is_blocked(friend) then
        raise insufficient_privilege using message = 'You can nudge only friends';
    end if;
    if exists (select from public.friend_notification_preferences where user_id = friend and friend_id = auth.uid() and muted) then return false; end if;
    perform pg_advisory_xact_lock(hashtext('nudge' || auth.uid()::text));
    if exists (select from public.nudges where from_user = auth.uid() and to_user = friend and created_at > now() - interval '1 day')
       or (select count(*) from public.nudges where from_user = auth.uid() and created_at > now() - interval '1 day') >= 10 then return false; end if;
    insert into public.nudges (from_user, to_user, kind) values (auth.uid(), friend, what);
    return true;
end $$;

revoke execute on function
    public.end_friendship_on_block(), public.is_blocked(uuid), public.in_challenge(uuid), public.owns_challenge(uuid), public.challenge_board(uuid),
    public.may_view_story(uuid), public.may_react(text, uuid), public.send_nudge(uuid, text)
    from public, anon, authenticated;
grant execute on function
    public.is_blocked(uuid), public.in_challenge(uuid), public.owns_challenge(uuid), public.challenge_board(uuid),
    public.may_view_story(uuid), public.may_react(text, uuid), public.send_nudge(uuid, text)
    to authenticated;

notify pgrst, 'reload schema';
