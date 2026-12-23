-- Mutual social sharing for the Atlas Social Activity widget.
-- Sharing is fail-closed: both accepted friends must have explicitly saved
-- their sharing preferences and enabled the same category.

alter table public.users
  add column if not exists share_sleep boolean not null default false,
  add column if not exists sharing_consent_at timestamptz;

alter table public.users alter column share_workouts set default false;
alter table public.users alter column share_meals set default false;

create or replace function public.shares_workouts(target uuid)
returns boolean language sql security definer stable
set search_path = public as $$
  select coalesce((
    select sharing_consent_at is not null and share_workouts
    from public.users where id = target
  ), false);
$$;

create or replace function public.shares_meals(target uuid)
returns boolean language sql security definer stable
set search_path = public as $$
  select coalesce((
    select sharing_consent_at is not null and share_meals
    from public.users where id = target
  ), false);
$$;

create or replace function public.shares_sleep(target uuid)
returns boolean language sql security definer stable
set search_path = public as $$
  select coalesce((
    select sharing_consent_at is not null and share_sleep
    from public.users where id = target
  ), false);
$$;

create or replace function public.mutually_shares(target uuid, category text)
returns boolean language sql security definer stable
set search_path = public as $$
  select coalesce((
    select
      viewer.sharing_consent_at is not null
      and owner.sharing_consent_at is not null
      and case category
        when 'workouts' then viewer.share_workouts and owner.share_workouts
        when 'meals' then viewer.share_meals and owner.share_meals
        when 'sleep' then viewer.share_sleep and owner.share_sleep
        else false
      end
    from public.users viewer
    join public.users owner on owner.id = target
    where viewer.id = auth.uid()
  ), false);
$$;

revoke all on function public.shares_workouts(uuid) from public;
revoke all on function public.shares_meals(uuid) from public;
revoke all on function public.shares_sleep(uuid) from public;
revoke all on function public.mutually_shares(uuid, text) from public;
grant execute on function public.shares_workouts(uuid) to authenticated;
grant execute on function public.shares_meals(uuid) to authenticated;
grant execute on function public.shares_sleep(uuid) to authenticated;
grant execute on function public.mutually_shares(uuid, text) to authenticated;

drop policy if exists "workouts: friends read" on public.workouts;
create policy "workouts: friends read" on public.workouts
  for select using (
    user_id = auth.uid()
    or (public.are_friends(auth.uid(), user_id) and public.mutually_shares(user_id, 'workouts'))
  );

drop policy if exists "workout_sets: friends read" on public.workout_sets;
create policy "workout_sets: friends read" on public.workout_sets
  for select using (
    exists (
      select 1 from public.workouts w
      where w.id = workout_id
        and (
          w.user_id = auth.uid()
          or (public.are_friends(auth.uid(), w.user_id) and public.mutually_shares(w.user_id, 'workouts'))
        )
    )
  );

drop policy if exists "run_details: friends read" on public.run_details;
create policy "run_details: friends read" on public.run_details
  for select using (
    exists (
      select 1 from public.workouts w
      where w.id = workout_id
        and (
          w.user_id = auth.uid()
          or (public.are_friends(auth.uid(), w.user_id) and public.mutually_shares(w.user_id, 'workouts'))
        )
    )
  );

drop policy if exists "food_logs: friends read" on public.food_logs;
create policy "food_logs: friends read" on public.food_logs
  for select using (
    user_id = auth.uid()
    or (public.are_friends(auth.uid(), user_id) and public.mutually_shares(user_id, 'meals'))
  );

-- Never expose full health rows to friends. Sleep is projected by the limited
-- feed function below, after its mutual consent check.
drop policy if exists "health_metrics: friends read" on public.health_metrics;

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
      coalesce(nullif(trim(u.display_name), ''), 'Friend') as friend_name,
      coalesce(nullif(trim(w.title), ''), initcap(replace(w.workout_type, '_', ' '))) as title,
      case when w.duration_seconds is null then 'Workout'
           else greatest(0, w.duration_seconds / 60)::text || ' min'
      end as detail,
      coalesce(w.ended_at, w.started_at) as occurred_at
    from public.workouts w
    join accepted_friends af on af.accepted_user_id = w.user_id
    join public.users u on u.id = w.user_id
    where public.mutually_shares(w.user_id, 'workouts')

    union all

    select
      'meal'::text,
      fl.user_id,
      fl.id,
      coalesce(nullif(trim(u.display_name), ''), 'Friend'),
      coalesce(nullif(trim(fl.description), ''), initcap(replace(fl.meal_type, '_', ' '))),
      coalesce(fl.calories::text || ' kcal', 'Meal logged'),
      fl.logged_at
    from public.food_logs fl
    join accepted_friends af on af.accepted_user_id = fl.user_id
    join public.users u on u.id = fl.user_id
    where public.mutually_shares(fl.user_id, 'meals')

    union all

    select
      'sleep'::text,
      hm.user_id,
      hm.id,
      coalesce(nullif(trim(u.display_name), ''), 'Friend'),
      'Sleep'::text,
      case when hm.sleep_hours is null then 'Sleep logged'
           else round(hm.sleep_hours::numeric, 1)::text || ' h'
      end,
      hm.date::timestamptz + interval '12 hours'
    from public.health_metrics hm
    join accepted_friends af on af.accepted_user_id = hm.user_id
    join public.users u on u.id = hm.user_id
    where hm.sleep_hours is not null
      and public.mutually_shares(hm.user_id, 'sleep')
  )
  select f.activity_kind, f.friend_id, f.item_id, f.friend_name,
         f.title, f.detail, f.occurred_at
  from feed f
  order by f.occurred_at desc
  limit least(greatest(coalesce(limit_count, 12), 1), 30);
$$;

revoke all on function public.friend_social_widget_feed(integer) from public;
grant execute on function public.friend_social_widget_feed(integer) to authenticated;

notify pgrst, 'reload schema';
