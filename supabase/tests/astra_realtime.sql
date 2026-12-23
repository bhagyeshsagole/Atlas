-- F-563. Runs on the local database only.
begin;

do $$
declare
  missing text;
begin
  select string_agg(expected, ', ') into missing
  from unnest(array['coach_messages', 'food_logs', 'friendships', 'workouts']) expected
  where not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = expected
  );
  if missing is not null then raise exception 'Not published: %', missing; end if;

  -- Health rows and tokens must never be broadcast.
  if exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and tablename in ('health_metrics', 'profiles', 'users', 'error_events')
  ) then raise exception 'A private table is published'; end if;
end $$;

-- A phone's token follows the account that used it last.
insert into auth.users (id, email) values
  ('00000000-0000-4000-8000-0000000000a1', 'first@atlas.invalid'),
  ('00000000-0000-4000-8000-0000000000a2', 'second@atlas.invalid');
insert into public.profiles (id, email, apns_token) values ('00000000-0000-4000-8000-0000000000a1', 'first@atlas.invalid', 'phone');

set local role authenticated;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-8000-0000000000a2","role":"authenticated"}', true);
insert into public.profiles (id, email, apns_token) values ('00000000-0000-4000-8000-0000000000a2', 'second@atlas.invalid', 'phone')
  on conflict (id) do update set apns_token = excluded.apns_token;
reset role;

do $$
begin
  if (select count(*) from public.profiles where apns_token = 'phone') <> 1
     or (select apns_token from public.profiles where id = '00000000-0000-4000-8000-0000000000a2') is distinct from 'phone' then
    raise exception 'The token did not move to the second account';
  end if;
end $$;

rollback;
