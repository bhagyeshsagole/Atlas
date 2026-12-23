-- Outbound sharing privacy: let a user hide their workouts and/or meals from
-- friends. Default true (share on) so existing behaviour is unchanged. Enforced
-- in RLS (not just the client) so turning sharing off actually removes read
-- access — a friend can't pull the data by any means, not just the app UI.

alter table public.users
  add column if not exists share_workouts boolean not null default true,
  add column if not exists share_meals    boolean not null default true;

-- SECURITY DEFINER helpers so the friend-read policies can consult the owner's
-- share flag without recursing through public.users' own RLS. Default true when
-- the row is somehow missing, matching the column default (fail open to the
-- pre-existing "friends can see it" behaviour, never fail into leaking a user
-- who explicitly turned sharing off — that case returns the stored false).
create or replace function public.shares_workouts(target uuid)
returns boolean language sql security definer stable
set search_path = public as $$
  select coalesce((select share_workouts from public.users where id = target), true);
$$;

create or replace function public.shares_meals(target uuid)
returns boolean language sql security definer stable
set search_path = public as $$
  select coalesce((select share_meals from public.users where id = target), true);
$$;

revoke all on function public.shares_workouts(uuid) from public;
revoke all on function public.shares_meals(uuid) from public;
grant execute on function public.shares_workouts(uuid) to authenticated;
grant execute on function public.shares_meals(uuid) to authenticated;

-- Rebuild the four friend-read policies added in 20260418000000_social.sql so a
-- friend can read the row only when the owner is still sharing that category.
-- (health_metrics / recovery is intentionally left alone — not part of this feature.)

drop policy if exists "workouts: friends read" on public.workouts;
create policy "workouts: friends read" on public.workouts
  for select using (
    user_id = auth.uid()
    or (public.are_friends(auth.uid(), user_id) and public.shares_workouts(user_id))
  );

drop policy if exists "workout_sets: friends read" on public.workout_sets;
create policy "workout_sets: friends read" on public.workout_sets
  for select using (
    exists (
      select 1 from public.workouts w
      where w.id = workout_id
        and (
          w.user_id = auth.uid()
          or (public.are_friends(auth.uid(), w.user_id) and public.shares_workouts(w.user_id))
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
          or (public.are_friends(auth.uid(), w.user_id) and public.shares_workouts(w.user_id))
        )
    )
  );

drop policy if exists "food_logs: friends read" on public.food_logs;
create policy "food_logs: friends read" on public.food_logs
  for select using (
    user_id = auth.uid()
    or (public.are_friends(auth.uid(), user_id) and public.shares_meals(user_id))
  );
