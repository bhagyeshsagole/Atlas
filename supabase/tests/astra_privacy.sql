-- psql only. Requires a disposable, already-migrated local Supabase instance.
-- Never invoke the app's push triggers, delete data, or load production fixtures.
\set ON_ERROR_STOP on
select :'HOST' = '127.0.0.1' and :'PORT' = '54322' as local_test \gset
\if :local_test
\else
  \echo 'Refusing a nonlocal test connection'
  \quit 1
\endif
begin;
set local statement_timeout = '5s';
do $$
begin
  if inet_server_addr() is null or inet_server_addr() not in ('127.0.0.1'::inet, '::1'::inet)
     and not (inet_server_addr() <<= '172.16.0.0/12'::inet) then
    raise exception 'Run only on isolated local PostgreSQL';
  end if;
  if exists (select from auth.users) then
    raise exception 'An empty test instance is required';
  end if;
  if exists (
    select from unnest(array['workouts','food_logs','health_metrics','friendships',
                            'social_shares','feedback','error_events','friend_notification_preferences']) t
    where not coalesce((select relrowsecurity from pg_class where oid=to_regclass('public.'||t)),false)
  ) then raise exception 'Expected a protected relation'; end if;
  if has_function_privilege('anon','public.friend_social_widget_feed(integer)','EXECUTE')
     or has_table_privilege('authenticated','public.feedback','SELECT')
     or has_table_privilege('authenticated','public.error_events','SELECT') then
    raise exception 'Excessive grants on an exposed surface';
  end if;
end $$;

insert into auth.users(id, raw_user_meta_data) values
 ('00000000-0000-4000-8000-000000000001','{}'),
 ('00000000-0000-4000-8000-000000000002','{}');
insert into public.health_metrics(user_id,date,readiness_score,sleep_hours)
values ('00000000-0000-4000-8000-000000000002',current_date,'green',8);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claim.role','authenticated',true);
do $$
begin
  if (select count(*) from public.users) <> 1 or exists (select from public.health_metrics) then
    raise exception 'Unrelated account visible';
  end if;
  if public.mutually_shares('00000000-0000-4000-8000-000000000002','sleep') then
    raise exception 'Missing consent failed open';
  end if;
  begin
    insert into public.feedback(user_id,category,rating,message,app_version,build_number,os_version,device_model)
    values ('00000000-0000-4000-8000-000000000002','general',3,'test feedback','1','1','test','test');
    raise exception 'Accepted another account as author';
  exception when insufficient_privilege then null;
  end;
end $$;
insert into public.feedback(category,rating,message,app_version,build_number,os_version,device_model)
values ('general',3,'test feedback','1','1','test','test');
reset role;
insert into public.friendships(from_user,to_user,status)
values ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002','accepted');
update public.users set sharing_consent_at=now(), share_sleep=true
where id in ('00000000-0000-4000-8000-000000000001','00000000-0000-4000-8000-000000000002');
set local role authenticated;
do $$
begin
  if exists (select from public.health_metrics) then raise exception 'Friend can read health row'; end if;
  if not exists (select from public.friend_social_widget_feed(12) where activity_kind='sleep') then
    raise exception 'Expected authorized sleep projection';
  end if;
end $$;
update public.users set share_sleep=false where id=auth.uid();
do $$
begin
  if exists (select from public.friend_social_widget_feed(12) where activity_kind='sleep') then
    raise exception 'Revoked sleep still visible';
  end if;
end $$;
rollback;
