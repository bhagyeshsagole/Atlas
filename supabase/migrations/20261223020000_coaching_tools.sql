-- Comments on one session, set, meal or day, weekly check-ins, targets and the weekly summary.

-- 1. Comments -----------------------------------------------------------------------
create table if not exists public.item_comments (
    id uuid primary key,
    athlete_id uuid not null references auth.users(id) on delete cascade,
    author_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    anchor text not null check (anchor in ('workout', 'set', 'meal', 'day', 'assignment')),
    anchor_id uuid,
    anchor_day date,
    body text not null check (char_length(trim(body)) between 1 and 2000),
    created_at timestamptz not null default now(),
    read_at timestamptz,
    check ((anchor = 'day') = (anchor_day is not null) and (anchor = 'day') = (anchor_id is null))
);
create index if not exists item_comments_athlete_idx on public.item_comments (athlete_id, created_at desc);
create index if not exists item_comments_anchor_idx on public.item_comments (anchor_id) where anchor_id is not null;

-- The coach website makes this table. A server without it has no assignments, and everything else still works.
create or replace function public.is_assignment(athlete uuid, item uuid)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare found_one boolean;
begin
    if to_regclass('public.assigned_programs') is null then return false; end if;
    execute 'select exists (select from public.assigned_programs where id = $1 and athlete_id = $2 and (athlete_id = auth.uid() or coach_id = auth.uid()))'
        into found_one using item, athlete;
    return found_one;
end $$;
revoke execute on function public.is_assignment(uuid, uuid) from public, anon, authenticated;

-- The item must belong to the athlete, and the writer must be allowed to see it.
create or replace function public.may_comment(athlete uuid, kind text, item uuid)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null
      and case kind
        when 'workout' then exists (select from public.workouts where id = item and user_id = athlete)
        when 'set' then exists (select from public.workout_sets s join public.workouts w on w.id = s.workout_id where s.id = item and w.user_id = athlete)
        when 'meal' then exists (select from public.food_logs where id = item and user_id = athlete)
        when 'assignment' then public.is_assignment(athlete, item)
        when 'day' then item is null
        else false
      end
      and (athlete = auth.uid()
           or (kind in ('workout', 'set') and public.may_view(athlete, 'workouts'))
           or (kind = 'meal' and public.may_view(athlete, 'nutrition_summary'))
           or (kind in ('day', 'assignment') and public.coaching_is_active(athlete)));
$$;

alter table public.item_comments enable row level security;
revoke all on public.item_comments from anon, authenticated;
grant select, insert, delete on public.item_comments to authenticated;
grant update (read_at) on public.item_comments to authenticated;

-- The athlete sees every comment on their own items. A coach or friend sees them only while they may see the item.
drop policy if exists "item_comments: read" on public.item_comments;
create policy "item_comments: read" on public.item_comments for select to authenticated
    using (athlete_id = (select auth.uid()) or author_id = (select auth.uid()) or public.may_comment(athlete_id, anchor, anchor_id));
drop policy if exists "item_comments: write" on public.item_comments;
create policy "item_comments: write" on public.item_comments for insert to authenticated
    with check (author_id = (select auth.uid()) and read_at is null and public.may_comment(athlete_id, anchor, anchor_id));
drop policy if exists "item_comments: mark read" on public.item_comments;
create policy "item_comments: mark read" on public.item_comments for update to authenticated
    using (athlete_id = (select auth.uid()) and author_id <> (select auth.uid())) with check (athlete_id = (select auth.uid()));
drop policy if exists "item_comments: remove" on public.item_comments;
create policy "item_comments: remove" on public.item_comments for delete to authenticated
    using ((select auth.uid()) in (author_id, athlete_id));

-- 2. Weekly check-ins ---------------------------------------------------------------
create table if not exists public.check_ins (
    id uuid primary key,
    athlete_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    coach_id uuid not null references auth.users(id) on delete cascade,
    week_start date not null check (extract(isodow from week_start) = 1),
    energy smallint check (energy between 1 and 5),
    soreness smallint check (soreness between 1 and 5),
    stress smallint check (stress between 1 and 5),
    wins text check (char_length(wins) <= 2000),
    struggles text check (char_length(struggles) <= 2000),
    question text check (char_length(question) <= 2000),
    sent_at timestamptz not null default now(),
    reply text check (char_length(reply) <= 4000),
    replied_at timestamptz,
    unique (athlete_id, coach_id, week_start)
);
create index if not exists check_ins_coach_idx on public.check_ins (coach_id, week_start desc);
alter table public.check_ins enable row level security;
revoke all on public.check_ins from anon, authenticated;
grant select, insert, delete on public.check_ins to authenticated;
-- The app sends a whole row again when it isn't sure that the first try arrived, and that needs these columns.
-- The trigger below keeps the people, the week and the ID as they were.
grant update (id, athlete_id, coach_id, week_start, energy, soreness, stress, wins, struggles, question, reply, replied_at) on public.check_ins to authenticated;

drop policy if exists "check_ins: read" on public.check_ins;
create policy "check_ins: read" on public.check_ins for select to authenticated
    using (athlete_id = (select auth.uid()) or (coach_id = (select auth.uid()) and public.coaching_is_active(athlete_id)));
drop policy if exists "check_ins: athlete sends" on public.check_ins;
create policy "check_ins: athlete sends" on public.check_ins for insert to authenticated
    with check (athlete_id = (select auth.uid()) and reply is null and replied_at is null and public.coaching_is_active(coach_id));
drop policy if exists "check_ins: change" on public.check_ins;
create policy "check_ins: change" on public.check_ins for update to authenticated
    using ((select auth.uid()) in (athlete_id, coach_id) and public.coaching_is_active(case when athlete_id = (select auth.uid()) then coach_id else athlete_id end));
drop policy if exists "check_ins: athlete removes" on public.check_ins;
create policy "check_ins: athlete removes" on public.check_ins for delete to authenticated using (athlete_id = (select auth.uid()));

-- Each side changes only its own half. After a reply the answers are fixed.
create or replace function public.guard_check_in()
returns trigger language plpgsql set search_path = public as $$
begin
    if auth.uid() is null then return new; end if;
    -- Two phones of one athlete can start the same week with different IDs. The first one stays.
    new.id := old.id;
    if (new.athlete_id, new.coach_id, new.week_start) is distinct from (old.athlete_id, old.coach_id, old.week_start) then
        raise insufficient_privilege using message = 'A check-in stays with its week and its people';
    end if;
    if auth.uid() = old.athlete_id then
        if (new.reply, new.replied_at) is distinct from (old.reply, old.replied_at) or old.replied_at is not null then
            raise insufficient_privilege using message = 'This check-in was answered';
        end if;
    elsif (new.energy, new.soreness, new.stress, new.wins, new.struggles, new.question)
          is distinct from (old.energy, old.soreness, old.stress, old.wins, old.struggles, old.question) then
        raise insufficient_privilege using message = 'Only the athlete can change the answers';
    end if;
    if new.reply is distinct from old.reply then new.replied_at := now(); end if;
    return new;
end $$;
drop trigger if exists trg_guard_check_in on public.check_ins;
create trigger trg_guard_check_in before update on public.check_ins for each row execute function public.guard_check_in();

-- 3. Targets a coach suggests -------------------------------------------------------
create table if not exists public.coach_targets (
    id uuid primary key,
    athlete_id uuid not null references auth.users(id) on delete cascade,
    coach_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
    kind text not null check (kind in ('nutrition', 'training_days', 'sleep', 'habit')),
    payload jsonb not null check (jsonb_typeof(payload) = 'object' and octet_length(payload::text) <= 10000),
    status text not null default 'pending' check (status in ('pending', 'accepted', 'declined', 'withdrawn')),
    created_at timestamptz not null default now(),
    answered_at timestamptz
);
create index if not exists coach_targets_athlete_idx on public.coach_targets (athlete_id, status);
alter table public.coach_targets enable row level security;
revoke all on public.coach_targets from anon, authenticated;
grant select, insert on public.coach_targets to authenticated;
grant update (status, answered_at) on public.coach_targets to authenticated;

drop policy if exists "coach_targets: read" on public.coach_targets;
create policy "coach_targets: read" on public.coach_targets for select to authenticated
    using ((select auth.uid()) in (athlete_id, coach_id));
drop policy if exists "coach_targets: coach suggests" on public.coach_targets;
create policy "coach_targets: coach suggests" on public.coach_targets for insert to authenticated
    with check (coach_id = (select auth.uid()) and status = 'pending' and answered_at is null and exists (
        select from public.coach_athlete_relationships r where r.coach_id = (select auth.uid()) and r.athlete_id = coach_targets.athlete_id and r.status = 'active'));
-- Nothing changes for the athlete until they accept.
drop policy if exists "coach_targets: athlete answers" on public.coach_targets;
create policy "coach_targets: athlete answers" on public.coach_targets for update to authenticated
    using (athlete_id = (select auth.uid()) and status = 'pending') with check (athlete_id = (select auth.uid()) and status in ('accepted', 'declined'));
drop policy if exists "coach_targets: coach withdraws" on public.coach_targets;
create policy "coach_targets: coach withdraws" on public.coach_targets for update to authenticated
    using (coach_id = (select auth.uid()) and status in ('pending', 'accepted')) with check (coach_id = (select auth.uid()) and status = 'withdrawn');

-- 4. The week in numbers ------------------------------------------------------------
-- The athlete sees everything. Anyone else gets the parts they were given, and null for the rest.
-- Averages cover the days that were logged and say how many there were.
create or replace function public.weekly_digest(athlete uuid, week_start date, zone text default 'UTC')
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
    first timestamptz := week_start::timestamp at time zone zone;
    last timestamptz := (week_start + 7)::timestamp at time zone zone;
    summary jsonb;
begin
    if auth.uid() is null or not (athlete = auth.uid() or exists (
        select from public.sharing_grants g where g.owner_id = athlete and g.viewer_id = auth.uid() and g.status = 'approved'
          and public.sharing_link_exists(g.owner_id, g.viewer_id, g.role))) then
        raise insufficient_privilege using message = 'This week is private';
    end if;
    summary := jsonb_build_object('athlete', athlete, 'week_start', week_start);
    summary := summary || jsonb_build_object('training', case when public.may_view(athlete, 'workouts') then (
        select jsonb_build_object('sessions', count(*), 'days', count(distinct (started_at at time zone zone)::date),
            'minutes', round(coalesce(sum(duration_seconds), 0) / 60.0),
            'by_type', coalesce((select jsonb_object_agg(t.workout_type, t.n) from (
                select workout_type, count(*) n from public.workouts where user_id = athlete and started_at >= first and started_at < last group by 1) t), '{}'),
            'volume_kg', (select round(sum(s.weight_kg * s.reps)) from public.workout_sets s join public.workouts w on w.id = s.workout_id
                where w.user_id = athlete and w.started_at >= first and w.started_at < last and not s.is_warmup))
        from public.workouts where user_id = athlete and started_at >= first and started_at < last) end);
    summary := summary || jsonb_build_object('climbing', case when public.may_view(athlete, 'climbing') then (
        select jsonb_build_object('climbs', count(*), 'sends', count(*) filter (where c.result <> 'project'), 'tries', coalesce(sum(attempts), 0))
        from public.climbing_logs c where user_id = athlete and logged_at >= first and logged_at < last) end);
    summary := summary || jsonb_build_object('nutrition', case when public.may_view(athlete, 'nutrition_summary') then (
        select jsonb_build_object('days_logged', count(*), 'calories', round(avg(kcal)), 'protein_g', round(avg(protein)))
        from (select sum(calories) kcal, sum(protein_g) protein from public.food_logs
              where user_id = athlete and logged_at >= first and logged_at < last group by (logged_at at time zone zone)::date) d) end);
    summary := summary || jsonb_build_object('sleep', case when public.may_view(athlete, 'sleep_summary') then (
        select jsonb_build_object('nights', count(*), 'hours', round(avg(sleep_hours)::numeric, 1))
        from public.health_metrics where user_id = athlete and date >= week_start and date < week_start + 7 and sleep_hours > 0) end);
    summary := summary || jsonb_build_object('recovery', case when public.may_view(athlete, 'recovery_summary') then (
        select coalesce(jsonb_object_agg(readiness, n), '{}') from (
            select readiness_score readiness, count(*) n from public.health_metrics
            where user_id = athlete and date >= week_start and date < week_start + 7
              and (hrv_ms is not null or resting_heart_rate is not null or sleep_hours is not null) group by 1) r) end);
    return summary;
end $$;

revoke execute on function public.may_comment(uuid, text, uuid), public.weekly_digest(uuid, date, text) from public, anon;
grant execute on function public.may_comment(uuid, text, uuid), public.weekly_digest(uuid, date, text) to authenticated;

notify pgrst, 'reload schema';
