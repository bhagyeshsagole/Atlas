-- Coach messages were never published, so the app only saw them after a relaunch.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'coach_messages'
  ) then
    alter publication supabase_realtime add table public.coach_messages;
  end if;
end $$;

-- A device belongs to the account that used it last. Without this, a second account on the
-- same phone leaves the first one's alerts arriving there.
create or replace function public.claim_apns_token()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.profiles set apns_token = null
  where apns_token = new.apns_token and id <> new.id;
  return new;
end;
$$;

revoke all on function public.claim_apns_token() from public, anon, authenticated;

drop trigger if exists profiles_claim_apns_token on public.profiles;
create trigger profiles_claim_apns_token
  after insert or update of apns_token on public.profiles
  for each row when (new.apns_token is not null)
  execute function public.claim_apns_token();

create index if not exists profiles_apns_token_idx on public.profiles (apns_token) where apns_token is not null;
