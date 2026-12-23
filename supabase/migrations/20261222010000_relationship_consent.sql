-- Access between two people must start with the person whose data it opens.
--
-- Before this, any signed-in user could insert an active coach relationship naming
-- themselves as the coach of anyone, and then read that person's workouts, meals and
-- health data. Users could also accept their own friend requests, write coach messages
-- as someone else, and send shares to strangers.

-- 1. Coaches ----------------------------------------------------------------------
-- The athlete asks. The coach accepts. Either of them can end it, and only the athlete
-- can ask again.

drop policy if exists "coach sees own relationships" on public.coach_athlete_relationships;
drop policy if exists "relationships: participants read" on public.coach_athlete_relationships;
drop policy if exists "relationships: athlete requests" on public.coach_athlete_relationships;
drop policy if exists "relationships: participants update" on public.coach_athlete_relationships;

create policy "relationships: participants read" on public.coach_athlete_relationships
    for select to authenticated using (coach_id = auth.uid() or athlete_id = auth.uid());

create policy "relationships: athlete requests" on public.coach_athlete_relationships
    for insert to authenticated
    with check (athlete_id = auth.uid() and coach_id <> auth.uid() and status = 'pending');

create policy "relationships: participants update" on public.coach_athlete_relationships
    for update to authenticated
    using (coach_id = auth.uid() or athlete_id = auth.uid())
    with check (coach_id = auth.uid() or athlete_id = auth.uid());

-- Row policies see the old row and the new row separately, so they can't tell which
-- change was made. This trigger can.
create or replace function public.guard_coach_relationship()
returns trigger language plpgsql set search_path = public as $$
declare
    me uuid := auth.uid();
begin
    if me is null then
        return new; -- service role and database administrators
    end if;
    if (new.id, new.coach_id, new.athlete_id) is distinct from (old.id, old.coach_id, old.athlete_id) then
        raise insufficient_privilege using message = 'A relationship cannot change its people';
    end if;
    if new.status is distinct from old.status and not (
        (me = old.coach_id and (old.status, new.status) in
            (('pending', 'active'), ('pending', 'ended'), ('active', 'paused'), ('active', 'ended'),
             ('paused', 'active'), ('paused', 'ended')))
        or (me = old.athlete_id and (new.status = 'ended' or (old.status = 'ended' and new.status = 'pending')))
    ) then
        raise insufficient_privilege using message = 'This change needs the other person';
    end if;
    if new.athlete_nickname is distinct from old.athlete_nickname and me <> old.coach_id then
        raise insufficient_privilege using message = 'Only the coach can change this nickname';
    end if;
    return new;
end $$;

drop trigger if exists trg_guard_coach_relationship on public.coach_athlete_relationships;
create trigger trg_guard_coach_relationship
    before update on public.coach_athlete_relationships
    for each row execute function public.guard_coach_relationship();

create or replace function public.coaching_is_active(person uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (
        select from public.coach_athlete_relationships
        where status = 'active'
          and ((coach_id = auth.uid() and athlete_id = person) or (athlete_id = auth.uid() and coach_id = person))
    );
$$;

-- 2. Coach messages ---------------------------------------------------------------
-- The sender writes and can delete. The recipient can only mark a message as read.

drop policy if exists "message participants" on public.coach_messages;
drop policy if exists "messages: participants read" on public.coach_messages;
drop policy if exists "messages: sender writes" on public.coach_messages;
drop policy if exists "messages: recipient marks read" on public.coach_messages;
drop policy if exists "messages: sender deletes" on public.coach_messages;

create policy "messages: participants read" on public.coach_messages
    for select to authenticated using (sender_id = auth.uid() or recipient_id = auth.uid());
create policy "messages: sender writes" on public.coach_messages
    for insert to authenticated
    with check (sender_id = auth.uid() and read_at is null and public.coaching_is_active(recipient_id));
create policy "messages: recipient marks read" on public.coach_messages
    for update to authenticated using (recipient_id = auth.uid()) with check (recipient_id = auth.uid());
create policy "messages: sender deletes" on public.coach_messages
    for delete to authenticated using (sender_id = auth.uid());

revoke update on public.coach_messages from anon, authenticated;
grant update (read_at) on public.coach_messages to authenticated;

-- 3. Friend requests --------------------------------------------------------------
-- A request starts as pending, and only the person who received it can answer.

drop policy if exists "friendships: sender insert" on public.friendships;
drop policy if exists "friendships: recipient update" on public.friendships;

create policy "friendships: sender insert" on public.friendships
    for insert to authenticated with check (from_user = auth.uid() and status = 'pending');
create policy "friendships: recipient update" on public.friendships
    for update to authenticated
    using (to_user = auth.uid() and status = 'pending')
    with check (to_user = auth.uid() and status in ('accepted', 'declined'));

revoke update on public.friendships from anon, authenticated;
grant update (status) on public.friendships to authenticated;

-- Answers only for the person asking, so friendships between other people stay private.
create or replace function public.are_friends(uid1 uuid, uid2 uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select (auth.uid() is null or auth.uid() in (uid1, uid2)) and exists (
        select from public.friendships
        where status = 'accepted'
          and ((from_user = uid1 and to_user = uid2) or (from_user = uid2 and to_user = uid1))
    );
$$;

-- 4. Shares -----------------------------------------------------------------------
-- Friends can share with each other. An active coach can send a template to an athlete.

drop policy if exists "social_shares: sender insert" on public.social_shares;
drop policy if exists "social_shares: recipient update" on public.social_shares;

create policy "social_shares: sender insert" on public.social_shares
    for insert to authenticated
    with check (from_user_id = auth.uid() and status = 'pending' and responded_at is null
                and (public.are_friends(auth.uid(), to_user_id) or public.coaching_is_active(to_user_id)));
create policy "social_shares: recipient update" on public.social_shares
    for update to authenticated
    using (to_user_id = auth.uid() and status = 'pending')
    with check (to_user_id = auth.uid() and status in ('accepted', 'declined'));

revoke update on public.social_shares from anon, authenticated;
grant update (status, responded_at) on public.social_shares to authenticated;

-- 5. Friend names -----------------------------------------------------------------
-- Friends could read the whole row, including height and weight. They need a name.
-- A name defaults to the email address at sign-up, so an address is left out.

drop policy if exists "users: friends read" on public.users;

create or replace function public.friend_names()
returns table (id uuid, display_name text)
language sql stable security definer set search_path = public as $$
    select u.id, case when u.display_name like '%@%' then null else nullif(trim(u.display_name), '') end
    from public.friendships f
    join public.users u on u.id = case when f.from_user = auth.uid() then f.to_user else f.from_user end
    where auth.uid() in (f.from_user, f.to_user) and f.status in ('accepted', 'pending');
$$;

-- The widget feed had the same address in it. Only friend_name changes here.
create or replace function public.friend_social_widget_feed(limit_count integer default 12)
returns table (
  activity_kind text,
  friend_id uuid,
  item_id uuid,
  friend_name text,
  title text,
  detail text,
  occurred_at timestamptz
)
language sql
security definer
stable
set search_path = public
as $$
  with accepted_friends as (
    select case
      when f.from_user = auth.uid() then f.to_user
      else f.from_user
    end as accepted_user_id
    from public.friendships f
    where f.status = 'accepted'
      and (f.from_user = auth.uid() or f.to_user = auth.uid())
  ), feed as (
    select
      'workout'::text as activity_kind,
      w.user_id as friend_id,
      w.id as item_id,
      coalesce('@' || n.username, case when u.display_name like '%@%' then null else nullif(trim(u.display_name), '') end, 'Friend') as friend_name,
      coalesce(nullif(trim(w.title), ''), initcap(replace(w.workout_type, '_', ' '))) as title,
      case when w.duration_seconds is null then 'Workout'
           else greatest(0, w.duration_seconds / 60)::text || ' min'
      end as detail,
      coalesce(w.ended_at, w.started_at) as occurred_at
    from public.workouts w
    join accepted_friends af on af.accepted_user_id = w.user_id
    join public.users u on u.id = w.user_id
    left join public.usernames n on n.user_id = w.user_id
    where public.mutually_shares(w.user_id, 'workouts')

    union all

    select
      'meal'::text,
      fl.user_id,
      fl.id,
      coalesce('@' || n.username, case when u.display_name like '%@%' then null else nullif(trim(u.display_name), '') end, 'Friend'),
      coalesce(nullif(trim(fl.description), ''), initcap(replace(fl.meal_type, '_', ' '))),
      coalesce(fl.calories::text || ' kcal', 'Meal logged'),
      fl.logged_at
    from public.food_logs fl
    join accepted_friends af on af.accepted_user_id = fl.user_id
    join public.users u on u.id = fl.user_id
    left join public.usernames n on n.user_id = fl.user_id
    where public.mutually_shares(fl.user_id, 'meals')

    union all

    select
      'sleep'::text,
      hm.user_id,
      hm.id,
      coalesce('@' || n.username, case when u.display_name like '%@%' then null else nullif(trim(u.display_name), '') end, 'Friend'),
      'Sleep'::text,
      case when hm.sleep_hours is null then 'Sleep logged'
           else round(hm.sleep_hours::numeric, 1)::text || ' h'
      end,
      hm.date::timestamptz + interval '12 hours'
    from public.health_metrics hm
    join accepted_friends af on af.accepted_user_id = hm.user_id
    join public.users u on u.id = hm.user_id
    left join public.usernames n on n.user_id = hm.user_id
    where hm.sleep_hours is not null
      and public.mutually_shares(hm.user_id, 'sleep')
  )
  select f.activity_kind, f.friend_id, f.item_id, f.friend_name,
         f.title, f.detail, f.occurred_at
  from feed f
  order by f.occurred_at desc
  limit least(greatest(coalesce(limit_count, 12), 1), 30);
$$;

-- 6. Anonymous callers ------------------------------------------------------------
-- Supabase grants every new function to anon by name, so revoking from public was not enough.

alter policy "workouts: friends read" on public.workouts to authenticated;
alter policy "workout_sets: friends read" on public.workout_sets to authenticated;
alter policy "run_details: friends read" on public.run_details to authenticated;
alter policy "food_logs: friends read" on public.food_logs to authenticated;

revoke execute on function
    public.are_friends(uuid, uuid), public.coaching_is_active(uuid), public.friend_names(),
    public.friend_social_widget_feed(integer), public.lookup_coach_by_code(integer),
    public.mutually_shares(uuid, text), public.shares_meals(uuid), public.shares_sleep(uuid), public.shares_workouts(uuid)
    from public, anon;
grant execute on function
    public.are_friends(uuid, uuid), public.coaching_is_active(uuid), public.friend_names()
    to authenticated;

notify pgrst, 'reload schema';
