-- Consent for one person, one role and one kind of data at a time.
--
-- The owner of the data gives and takes access. A viewer can only ask. Clients can't write
-- to the table. They call request_access, set_access and leave_access below.

create table if not exists public.sharing_grants (
    owner_id uuid not null references auth.users(id) on delete cascade,
    viewer_id uuid not null references auth.users(id) on delete cascade,
    role text not null check (role in ('coach', 'friend', 'partner')),
    metric text not null check (metric in (
        'workouts', 'climbing', 'nutrition_summary', 'sleep_summary', 'recovery_summary', 'body_metrics', 'journal_tags')),
    status text not null default 'pending' check (status in ('pending', 'approved', 'declined', 'revoked')),
    requested_at timestamptz not null default now(),
    answered_at timestamptz,
    primary key (owner_id, viewer_id, role, metric),
    check (owner_id <> viewer_id)
);
create index if not exists sharing_grants_viewer_idx on public.sharing_grants (viewer_id, status);

-- What happened and who did it. Only the owner of the data can read it.
create table if not exists public.sharing_events (
    id bigint generated always as identity primary key,
    owner_id uuid not null references auth.users(id) on delete cascade,
    viewer_id uuid references auth.users(id) on delete set null,
    actor_id uuid references auth.users(id) on delete set null,
    role text not null,
    metric text not null,
    status text not null,
    happened_at timestamptz not null default now()
);
create index if not exists sharing_events_owner_idx on public.sharing_events (owner_id, happened_at desc);

alter table public.sharing_grants enable row level security;
alter table public.sharing_events enable row level security;
revoke all on public.sharing_grants, public.sharing_events from anon, authenticated;
grant select on public.sharing_grants, public.sharing_events to authenticated;

drop policy if exists "sharing_grants: both read" on public.sharing_grants;
create policy "sharing_grants: both read" on public.sharing_grants
    for select to authenticated using ((select auth.uid()) in (owner_id, viewer_id));
drop policy if exists "sharing_events: owner reads" on public.sharing_events;
create policy "sharing_events: owner reads" on public.sharing_events
    for select to authenticated using (owner_id = (select auth.uid()));

create or replace function public.log_sharing_event()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if tg_op = 'INSERT' or new.status is distinct from old.status then
        insert into public.sharing_events (owner_id, viewer_id, actor_id, role, metric, status)
        values (new.owner_id, new.viewer_id, auth.uid(), new.role, new.metric, new.status);
    end if;
    return new;
end $$;
drop trigger if exists trg_log_sharing_event on public.sharing_grants;
create trigger trg_log_sharing_event after insert or update on public.sharing_grants
    for each row execute function public.log_sharing_event();

-- The relationship that a role needs. Without it a grant opens nothing.
create or replace function public.sharing_link_exists(owner uuid, viewer uuid, as_role text)
returns boolean language sql stable security definer set search_path = public as $$
    select case as_role
        when 'coach' then exists (
            select from public.coach_athlete_relationships
            where athlete_id = owner and coach_id = viewer and status = 'active')
        when 'friend' then exists (
            select from public.friendships where status = 'accepted'
              and ((from_user = owner and to_user = viewer) or (from_user = viewer and to_user = owner)))
        when 'partner' then exists (
            select from public.friendships where status = 'accepted'
              and ((from_user = owner and to_user = viewer) or (from_user = viewer and to_user = owner)))
        else false
    end;
$$;

-- The one question every policy and summary asks.
create or replace function public.may_view(owner uuid, wanted text)
returns boolean language sql stable security definer set search_path = public as $$
    select auth.uid() is not null and (owner = auth.uid() or exists (
        select from public.sharing_grants g
        where g.owner_id = owner and g.viewer_id = auth.uid() and g.metric = wanted and g.status = 'approved'
          and public.sharing_link_exists(g.owner_id, g.viewer_id, g.role)));
$$;

-- A viewer asks. An open request or a given approval stays as it is. After a "no" they can ask again in a week.
create or replace function public.request_access(owner uuid, as_role text, metrics text[])
returns integer language plpgsql security definer set search_path = public as $$
declare changed integer;
begin
    if auth.uid() is null or owner = auth.uid() or not public.sharing_link_exists(owner, auth.uid(), as_role) then
        raise insufficient_privilege using message = 'You can ask only people you are connected with';
    end if;
    insert into public.sharing_grants as g (owner_id, viewer_id, role, metric)
    select distinct owner, auth.uid(), as_role, m from unnest(metrics) m
    on conflict (owner_id, viewer_id, role, metric) do update
        set status = 'pending', requested_at = now(), answered_at = null
        where g.status in ('declined', 'revoked') and g.answered_at < now() - interval '7 days';
    get diagnostics changed = row_count;
    return changed;
end $$;

-- The owner sets exactly what one person sees. Anything left out is closed at once.
create or replace function public.set_access(viewer uuid, as_role text, metrics text[])
returns void language plpgsql security definer set search_path = public as $$
begin
    if auth.uid() is null or viewer = auth.uid() then
        raise insufficient_privilege using message = 'Sign in to change sharing';
    end if;
    -- Closing access never depends on the relationship.
    update public.sharing_grants
        set status = case status when 'pending' then 'declined' else 'revoked' end, answered_at = now()
        where owner_id = auth.uid() and viewer_id = viewer and role = as_role
          and status in ('pending', 'approved') and not (metric = any(coalesce(metrics, '{}')));
    if coalesce(cardinality(metrics), 0) = 0 then return; end if;
    if not public.sharing_link_exists(auth.uid(), viewer, as_role) then
        raise insufficient_privilege using message = 'You can share only with people you are connected with';
    end if;
    insert into public.sharing_grants as g (owner_id, viewer_id, role, metric, status, answered_at)
    select distinct auth.uid(), viewer, as_role, m, 'approved', now() from unnest(metrics) m
    on conflict (owner_id, viewer_id, role, metric) do update
        set status = 'approved', answered_at = now() where g.status <> 'approved';
end $$;

-- A viewer stops seeing someone's data or withdraws a request.
create or replace function public.leave_access(owner uuid)
returns void language sql security definer set search_path = public as $$
    update public.sharing_grants set status = 'revoked', answered_at = now()
    where owner_id = owner and viewer_id = auth.uid() and status in ('pending', 'approved');
$$;

-- Ending a friendship or coaching closes the grants for good. Connecting again starts from nothing.
create or replace function public.close_grants_with_link()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    if tg_table_name = 'friendships' then
        if tg_op = 'UPDATE' and new.status = 'accepted' then return new; end if;
        update public.sharing_grants set status = 'revoked', answered_at = now()
        where role in ('friend', 'partner') and status in ('pending', 'approved')
          and ((owner_id = old.from_user and viewer_id = old.to_user) or (owner_id = old.to_user and viewer_id = old.from_user));
    else
        -- A pause closes access too, through sharing_link_exists, and keeps the choice for when coaching goes on.
        if tg_op = 'UPDATE' and new.status in ('active', 'paused') then return new; end if;
        update public.sharing_grants set status = 'revoked', answered_at = now()
        where role = 'coach' and status in ('pending', 'approved') and owner_id = old.athlete_id and viewer_id = old.coach_id;
    end if;
    return coalesce(new, old);
end $$;
drop trigger if exists trg_close_grants on public.friendships;
create trigger trg_close_grants after update or delete on public.friendships
    for each row execute function public.close_grants_with_link();
drop trigger if exists trg_close_grants on public.coach_athlete_relationships;
create trigger trg_close_grants after update or delete on public.coach_athlete_relationships
    for each row execute function public.close_grants_with_link();

-- What a viewer gets ----------------------------------------------------------------
-- Health data leaves as a summary. Heart rate and HRV never do.

create or replace function public.shared_sleep(owner uuid, days integer default 14)
returns table (day date, hours double precision)
language sql stable security definer set search_path = public as $$
    select date, sleep_hours from public.health_metrics
    where user_id = owner and sleep_hours > 0 and date > current_date - least(greatest(days, 1), 90)
      and public.may_view(owner, 'sleep_summary')
    order by date desc;
$$;

create or replace function public.shared_recovery(owner uuid, days integer default 14)
returns table (day date, readiness text)
language sql stable security definer set search_path = public as $$
    select date, readiness_score from public.health_metrics
    where user_id = owner and date > current_date - least(greatest(days, 1), 90)
      -- Without a measurement the stored word is only a default.
      and (hrv_ms is not null or resting_heart_rate is not null or sleep_hours is not null)
      and public.may_view(owner, 'recovery_summary')
    order by date desc;
$$;

create or replace function public.shared_nutrition(owner uuid, zone text default 'UTC', days integer default 14)
returns table (day date, meals integer, calories integer, protein_g double precision, carbs_g double precision, fat_g double precision)
language sql stable security definer set search_path = public as $$
    select (logged_at at time zone zone)::date, count(*)::integer, sum(calories)::integer, sum(food_logs.protein_g), sum(food_logs.carbs_g), sum(food_logs.fat_g)
    from public.food_logs
    where user_id = owner and logged_at > now() - make_interval(days => least(greatest(days, 1), 90))
      and public.may_view(owner, 'nutrition_summary')
    group by 1 order by 1 desc;
$$;

create or replace function public.shared_journal(owner uuid, days integer default 14)
returns table (day date, tag text, level smallint)
language sql stable security definer set search_path = public as $$
    select j.day, j.tag, j.level from public.journal_entries j
    where j.user_id = owner and j.day > current_date - least(greatest(days, 1), 90)
      and public.may_view(owner, 'journal_tags')
    order by j.day desc, j.tag;
$$;

drop policy if exists "workouts: granted read" on public.workouts;
create policy "workouts: granted read" on public.workouts
    for select to authenticated using (public.may_view(user_id, 'workouts'));
drop policy if exists "workout_sets: granted read" on public.workout_sets;
create policy "workout_sets: granted read" on public.workout_sets
    for select to authenticated using (exists (
        select from public.workouts w where w.id = workout_id and public.may_view(w.user_id, 'workouts')));
drop policy if exists "climbing_logs: granted read" on public.climbing_logs;
create policy "climbing_logs: granted read" on public.climbing_logs
    for select to authenticated using (public.may_view(user_id, 'climbing'));
drop policy if exists "body_weights: granted read" on public.body_weights;
create policy "body_weights: granted read" on public.body_weights
    for select to authenticated using (public.may_view(user_id, 'body_metrics'));
-- run_details is left out, because a route shows where someone lives.

revoke execute on function
    public.sharing_link_exists(uuid, uuid, text), public.may_view(uuid, text), public.log_sharing_event(), public.close_grants_with_link(),
    public.request_access(uuid, text, text[]), public.set_access(uuid, text, text[]), public.leave_access(uuid),
    public.shared_sleep(uuid, integer), public.shared_recovery(uuid, integer), public.shared_nutrition(uuid, text, integer), public.shared_journal(uuid, integer)
    from public, anon, authenticated;
grant execute on function
    public.may_view(uuid, text), public.request_access(uuid, text, text[]), public.set_access(uuid, text, text[]), public.leave_access(uuid),
    public.shared_sleep(uuid, integer), public.shared_recovery(uuid, integer), public.shared_nutrition(uuid, text, integer), public.shared_journal(uuid, integer)
    to authenticated;

notify pgrst, 'reload schema';
