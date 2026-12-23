-- A daily count of AI requests for each account, and the push for a nudge.

create table if not exists public.ai_usage (
    user_id uuid not null references auth.users(id) on delete cascade,
    day date not null default current_date,
    requests integer not null default 0,
    primary key (user_id, day)
);
alter table public.ai_usage enable row level security;
revoke all on public.ai_usage from anon, authenticated;
grant select on public.ai_usage to authenticated;
drop policy if exists "ai_usage: own" on public.ai_usage;
create policy "ai_usage: own" on public.ai_usage for select to authenticated using (user_id = (select auth.uid()));

create or replace function public.count_ai_request(person uuid)
returns integer language sql security definer set search_path = public as $$
    insert into public.ai_usage as u (user_id, day, requests) values (person, current_date, 1)
    on conflict (user_id, day) do update set requests = u.requests + 1
    returning requests;
$$;
revoke execute on function public.count_ai_request(uuid) from public, anon, authenticated;
grant execute on function public.count_ai_request(uuid) to service_role;

-- Uses the same two Vault secrets as notify_friend_activity(). Without them it does nothing.
create or replace function public.push_nudge()
returns trigger language plpgsql security definer set search_path = public, vault as $$
declare
    webhook_url text;
    webhook_secret text;
begin
    select decrypted_secret into webhook_url from vault.decrypted_secrets where name = 'friend_activity_webhook_url' order by created_at desc limit 1;
    select decrypted_secret into webhook_secret from vault.decrypted_secrets where name = 'friend_activity_webhook_secret' order by created_at desc limit 1;
    if coalesce(webhook_url, '') = '' or coalesce(webhook_secret, '') = '' then return new; end if;
    perform net.http_post(
        url := webhook_url,
        headers := jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', webhook_secret),
        body := jsonb_build_object('userId', new.from_user, 'activityType', 'nudge',
            'summary', jsonb_build_object('id', new.id, 'toUser', new.to_user, 'nudge', new.kind)));
    return new;
exception when others then
    -- The nudge itself is saved even when the push can't be sent.
    return new;
end $$;
revoke execute on function public.push_nudge() from public, anon, authenticated;
drop trigger if exists trg_push_nudge on public.nudges;
create trigger trg_push_nudge after insert on public.nudges for each row execute function public.push_nudge();

notify pgrst, 'reload schema';
