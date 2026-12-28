-- Keys that let an assistant of the person's choice read their Atlas data through the `mcp` function.
-- The phone makes the key and shows it once. The server has only its SHA-256 hash, so nobody can read a key here.
-- Every statement can run twice.

create table if not exists public.assistant_keys (
    id uuid primary key,
    user_id uuid not null default auth.uid() references public.users(id) on delete cascade,
    name text not null check (char_length(name) between 1 and 40),
    key_hash text not null unique check (key_hash ~ '^[0-9a-f]{64}$'),
    -- Weight, sleep, the journal and workouts from Apple Health. Off until the person turns it on.
    shares_health boolean not null default false,
    created_at timestamptz not null default now(),
    last_used_at timestamptz,
    minute_started_at timestamptz not null default now(),
    calls_in_minute integer not null default 0
);
create index if not exists assistant_keys_owner_idx on public.assistant_keys (user_id);

alter table public.assistant_keys enable row level security;
drop policy if exists "assistant_keys: own" on public.assistant_keys;
create policy "assistant_keys: own" on public.assistant_keys for all to authenticated
    using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- Nobody reads the hash back, and only the switch for health data can change later.
revoke all on public.assistant_keys from anon, authenticated;
grant select (id, user_id, name, shares_health, created_at, last_used_at) on public.assistant_keys to authenticated;
grant insert (id, name, key_hash, shares_health) on public.assistant_keys to authenticated;
grant update (shares_health) on public.assistant_keys to authenticated;
grant delete on public.assistant_keys to authenticated;

create or replace function public.limit_assistant_keys()
returns trigger language plpgsql security definer set search_path = public as $$
begin
    -- One at a time for each person, so two phones can't both add the last one.
    perform pg_advisory_xact_lock(hashtextextended(new.user_id::text, 7));
    if (select count(*) from public.assistant_keys where user_id = new.user_id) >= 5 then
        raise exception 'too_many_keys' using errcode = 'P0001';
    end if;
    return new;
end $$;
revoke all on function public.limit_assistant_keys() from public, anon, authenticated;
drop trigger if exists trg_limit_assistant_keys on public.assistant_keys;
create trigger trg_limit_assistant_keys before insert on public.assistant_keys
    for each row execute function public.limit_assistant_keys();

-- Finds the owner of a key and counts the call. No row means that the key doesn't work.
-- A key that nobody used for 90 days stops working.
create or replace function public.use_assistant_key(hash text)
returns table (person uuid, health boolean, is_limited boolean)
language sql security definer set search_path = public as $$
    update public.assistant_keys k set
        last_used_at = now(),
        calls_in_minute = case when k.minute_started_at < now() - interval '1 minute' then 1 else k.calls_in_minute + 1 end,
        minute_started_at = case when k.minute_started_at < now() - interval '1 minute' then now() else k.minute_started_at end
    where k.key_hash = hash and coalesce(k.last_used_at, k.created_at) > now() - interval '90 days'
    returning k.user_id, k.shares_health, k.calls_in_minute > 60
$$;
revoke all on function public.use_assistant_key(text) from public, anon, authenticated;
grant execute on function public.use_assistant_key(text) to service_role;
