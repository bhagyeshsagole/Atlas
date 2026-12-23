-- OWNER DECISION. Run this last, and only after the app version with the coach access screen is out.
--
-- Until now an accepted coach could read all of an athlete's meals and the full health row with heart rate and HRV.
-- After this, a coach reads only what the athlete approved, item by item. The coach website uses the same
-- policies, so its health view stays empty until the athlete approves it.

-- Accepted coaches keep training and meals. Health needs a clear yes, so it isn't copied.
-- A coach never could read single climbs, so those need a yes too.
insert into public.sharing_grants (owner_id, viewer_id, role, metric, status, answered_at)
select r.athlete_id, r.coach_id, 'coach', m, 'approved', now()
from public.coach_athlete_relationships r, unnest(array['workouts', 'nutrition_summary']) m
where r.status in ('active', 'paused') and r.athlete_id <> r.coach_id
on conflict do nothing;

-- Accepting a coach keeps meaning what it means today. The athlete can turn off each item afterwards.
create or replace function public.open_coach_grants()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if new.status = 'active' and new.athlete_id <> new.coach_id and (tg_op = 'INSERT' or old.status not in ('active', 'paused')) then
        insert into public.sharing_grants as g (owner_id, viewer_id, role, metric, status, answered_at)
        select new.athlete_id, new.coach_id, 'coach', m, 'approved', now() from unnest(array['workouts', 'nutrition_summary']) m
        on conflict (owner_id, viewer_id, role, metric) do update set status = 'approved', answered_at = now() where g.status <> 'approved';
    end if;
    return new;
end $$;
revoke execute on function public.open_coach_grants() from public, anon, authenticated;
drop trigger if exists trg_open_coach_grants on public.coach_athlete_relationships;
create trigger trg_open_coach_grants after insert or update on public.coach_athlete_relationships
    for each row execute function public.open_coach_grants();

create or replace function public.coach_may_view(athlete uuid, wanted text)
returns boolean language sql stable security definer set search_path = public as $$
    select exists (
        select from public.sharing_grants g where g.owner_id = athlete and g.viewer_id = auth.uid() and g.role = 'coach'
          and g.metric = wanted and g.status = 'approved' and public.sharing_link_exists(athlete, auth.uid(), 'coach'));
$$;
revoke execute on function public.coach_may_view(uuid, text) from public, anon;
grant execute on function public.coach_may_view(uuid, text) to authenticated;

do $$ begin
    if exists (select from pg_policies where tablename = 'health_metrics' and policyname = 'coach reads athlete health_metrics') then
        -- The row has heart rate and HRV in it, so it needs both approvals.
        alter policy "coach reads athlete health_metrics" on public.health_metrics
            using (public.coach_may_view(user_id, 'recovery_summary') and public.coach_may_view(user_id, 'sleep_summary'));
    end if;
    if exists (select from pg_policies where tablename = 'food_logs' and policyname = 'coach reads athlete food_logs') then
        alter policy "coach reads athlete food_logs" on public.food_logs using (public.coach_may_view(user_id, 'nutrition_summary'));
    end if;
    if exists (select from pg_policies where tablename = 'workouts' and policyname = 'coach reads athlete workouts') then
        alter policy "coach reads athlete workouts" on public.workouts using (public.coach_may_view(user_id, 'workouts'));
    end if;
    if exists (select from pg_policies where tablename = 'workout_sets' and policyname = 'coach reads athlete workout_sets') then
        alter policy "coach reads athlete workout_sets" on public.workout_sets using (exists (
            select from public.workouts w where w.id = workout_id and public.coach_may_view(w.user_id, 'workouts')));
    end if;
    if exists (select from pg_policies where tablename = 'run_details' and policyname = 'coach reads athlete run_details') then
        alter policy "coach reads athlete run_details" on public.run_details using (exists (
            select from public.workouts w where w.id = workout_id and public.coach_may_view(w.user_id, 'workouts')));
    end if;
end $$;

notify pgrst, 'reload schema';
