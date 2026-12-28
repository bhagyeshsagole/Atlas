-- More of what WHOOP measures, and what the person allows Atlas to do with it.
-- WHOOP's terms for apps (October 6, 2026, section 4) ask for the person's own consent before an app keeps its data or
-- passes it on. The consent sits on the connection, so ending the connection ends every permission with it.
-- Every statement can run twice.

alter table public.wearable_connections
    -- When the person agreed that Atlas keeps their WHOOP days until they disconnect.
    add column if not exists consented_at timestamptz,
    -- WHOOP data in questions to Ask, and for assistants that may read body data. Both are off until the person turns them on.
    add column if not exists ask_at timestamptz,
    add column if not exists assistants_at timestamptz,
    add column if not exists height_cm double precision check (height_cm between 50 and 300),
    add column if not exists weight_kg double precision check (weight_kg between 20 and 500),
    add column if not exists max_heart_rate double precision check (max_heart_rate between 60 and 260);
grant select (consented_at, ask_at, assistants_at, height_cm, weight_kg, max_heart_rate) on public.wearable_connections to authenticated;

alter table public.wearable_days
    add column if not exists asleep_from timestamptz,
    add column if not exists awake_at timestamptz,
    add column if not exists light_minutes double precision check (light_minutes >= 0),
    add column if not exists deep_minutes double precision check (deep_minutes >= 0),
    add column if not exists rem_minutes double precision check (rem_minutes >= 0),
    add column if not exists awake_minutes double precision check (awake_minutes >= 0),
    add column if not exists disturbances integer check (disturbances >= 0),
    add column if not exists sleep_need_hours double precision check (sleep_need_hours >= 0),
    add column if not exists sleep_performance double precision check (sleep_performance >= 0),
    add column if not exists sleep_consistency double precision check (sleep_consistency >= 0),
    add column if not exists sleep_efficiency double precision check (sleep_efficiency >= 0),
    add column if not exists blood_oxygen double precision check (blood_oxygen between 0 and 100),
    add column if not exists skin_temperature_c double precision,
    -- Of the day that began with this night. It grows until the next one.
    add column if not exists strain double precision check (strain between 0 and 21),
    add column if not exists energy_kcal double precision check (energy_kcal >= 0),
    add column if not exists steps integer check (steps >= 0);

alter table public.wearable_workouts
    -- Minutes in WHOOP's heart rate zones 0 to 5.
    add column if not exists zone_minutes double precision[] check (zone_minutes is null or cardinality(zone_minutes) = 6),
    add column if not exists climbed_m double precision check (climbed_m >= 0);

-- Disconnecting deletes what came from the strap, whoever deletes the connection.
create or replace function public.forget_wearable()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    delete from public.wearable_days where user_id = old.user_id and provider = old.provider;
    delete from public.wearable_workouts where user_id = old.user_id and provider = old.provider;
    return old;
end $$;
revoke all on function public.forget_wearable() from public, anon, authenticated;
drop trigger if exists trg_forget_wearable on public.wearable_connections;
create trigger trg_forget_wearable after delete on public.wearable_connections
    for each row execute function public.forget_wearable();

notify pgrst, 'reload schema';
