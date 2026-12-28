-- psql only. Requires a disposable, already-migrated local Supabase instance.
\set ON_ERROR_STOP on
select :'HOST' = '127.0.0.1' and :'PORT' = '54322' as local_test \gset
\if :local_test
\else
  \echo 'Refusing a nonlocal test connection'
  \quit 1
\endif
begin;
set local statement_timeout = '5s';
do $$ begin
  if exists (select from auth.users) then raise exception 'An empty test instance is required'; end if;
end $$;
insert into auth.users(id, raw_user_meta_data) values
 ('00000000-0000-4000-8000-000000000001','{}'), ('00000000-0000-4000-8000-000000000002','{}');
insert into public.wearable_connections (user_id, provider, provider_user, access_token, refresh_token, expires_at, scopes, consented_at) values
 ('00000000-0000-4000-8000-000000000001', 'whoop', '1', 'secret', 'secret', now(), 'offline', now()),
 ('00000000-0000-4000-8000-000000000002', 'whoop', '2', 'secret', 'secret', now(), 'offline', now());
insert into public.wearable_days (user_id, provider, day, sleep_hours, strain, deep_minutes)
 select user_id, 'whoop', current_date, 7, 12.5, 60 from public.wearable_connections;
insert into public.wearable_workouts (user_id, provider, id, started_at, ended_at, zone_minutes)
 select user_id, 'whoop', gen_random_uuid(), now() - interval '1 hour', now(), array[0, 1, 2, 3, 4, 5] from public.wearable_connections;

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
do $$ begin
  if (select count(*) from public.wearable_days) <> 1 or (select count(*) from public.wearable_workouts) <> 1 then raise exception 'Someone else''s days are visible'; end if;
  if (select ask_at is not null or assistants_at is not null or consented_at is null from public.wearable_connections) then raise exception 'Sharing has to be off at first'; end if;
  begin perform access_token from public.wearable_connections; raise exception 'A token can be read';
  exception when insufficient_privilege then null; end;
  -- Only the server changes a permission, so a phone can't invent a consent.
  begin update public.wearable_connections set ask_at = now(); raise exception 'A phone wrote the consent';
  exception when insufficient_privilege then null; end;
  begin delete from public.wearable_days; raise exception 'A phone deleted days';
  exception when insufficient_privilege then null; end;
end $$;

reset role;
-- Leaving deletes this person's days and workouts and nobody else's.
delete from public.wearable_connections where user_id = '00000000-0000-4000-8000-000000000001';
do $$ begin
  if exists (select from public.wearable_days where user_id = '00000000-0000-4000-8000-000000000001')
    or exists (select from public.wearable_workouts where user_id = '00000000-0000-4000-8000-000000000001') then raise exception 'Days outlive the connection'; end if;
  if (select count(*) from public.wearable_days) <> 1 or (select count(*) from public.wearable_workouts) <> 1 then raise exception 'Another person lost days'; end if;
end $$;
delete from auth.users where id = '00000000-0000-4000-8000-000000000002';
do $$ begin if exists (select from public.wearable_days) or exists (select from public.wearable_connections) then raise exception 'Days outlive the account'; end if; end $$;
rollback;
