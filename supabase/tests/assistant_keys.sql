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

set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
insert into public.assistant_keys (id, name, key_hash) values ('00000000-0000-4000-8000-0000000000a1', 'Claude', repeat('a', 64));
do $$ begin
  if (select shares_health from public.assistant_keys) then raise exception 'Health data has to be off at first'; end if;
  begin perform key_hash from public.assistant_keys; raise exception 'The hash can be read';
  exception when insufficient_privilege then null; end;
  begin insert into public.assistant_keys (id, user_id, name, key_hash) values (gen_random_uuid(), '00000000-0000-4000-8000-000000000002', 'x', repeat('b', 64)); raise exception 'A key for someone else';
  exception when insufficient_privilege then null; end;
  begin update public.assistant_keys set key_hash = repeat('c', 64); raise exception 'The hash can change';
  exception when insufficient_privilege then null; end;
  begin insert into public.assistant_keys (id, name, key_hash) values (gen_random_uuid(), 'x', 'atlas_plain'); raise exception 'A plain key was stored';
  exception when check_violation then null; end;
  begin perform public.use_assistant_key(repeat('a', 64)); raise exception 'Anyone can look up keys';
  exception when insufficient_privilege then null; end;
end $$;
insert into public.assistant_keys (id, name, key_hash) select gen_random_uuid(), 'k'||n, lpad(n::text, 64, '0') from generate_series(1, 4) n;
do $$ begin
  insert into public.assistant_keys (id, name, key_hash) values (gen_random_uuid(), 'sixth', repeat('d', 64));
  raise exception 'Six keys';
exception when raise_exception then if sqlerrm <> 'too_many_keys' then raise; end if; end $$;
update public.assistant_keys set shares_health = true where id = '00000000-0000-4000-8000-0000000000a1';

-- Another person sees and removes nothing.
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000002',true);
do $$ declare gone int; begin
  if exists (select from public.assistant_keys) then raise exception 'Another account sees a key'; end if;
  delete from public.assistant_keys;
  get diagnostics gone = row_count;
  if gone > 0 then raise exception 'Another account removed a key'; end if;
end $$;

reset role;
do $$ declare found record; begin
  select * into found from public.use_assistant_key(repeat('a', 64));
  if found.person <> '00000000-0000-4000-8000-000000000001' or not found.health or found.is_limited then raise exception 'Wrong owner'; end if;
  for n in 1..60 loop select * into found from public.use_assistant_key(repeat('a', 64)); end loop;
  if not found.is_limited then raise exception 'No limit'; end if;
  update public.assistant_keys set minute_started_at = now() - interval '2 minutes' where key_hash = repeat('a', 64);
  select * into found from public.use_assistant_key(repeat('a', 64));
  if found.is_limited then raise exception 'The limit never ends'; end if;
  if exists (select from public.use_assistant_key(repeat('f', 64))) then raise exception 'An unknown key works'; end if;
  update public.assistant_keys set last_used_at = now() - interval '91 days' where key_hash = repeat('a', 64);
  if exists (select from public.use_assistant_key(repeat('a', 64))) then raise exception 'A forgotten key works'; end if;
end $$;
delete from auth.users where id = '00000000-0000-4000-8000-000000000001';
do $$ begin if exists (select from public.assistant_keys) then raise exception 'Keys outlive the account'; end if; end $$;
rollback;
