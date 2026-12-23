-- Challenges, stories, reactions, nudges, blocks and wearables. Runs on the local database only.
\set ON_ERROR_STOP on
begin;
set local statement_timeout = '20s';

create function pg_temp.me(who text) returns void language plpgsql as $$
begin
    perform set_config('role', case when who = 'anon' then 'anon' else 'authenticated' end, true);
    perform set_config('request.jwt.claims', case when who = 'anon' then '{"role":"anon"}'
        else json_build_object('sub', '00000000-0000-4000-8000-0000000000' || who, 'role', 'authenticated')::text end, true);
end $$;
create function pg_temp.id(who text) returns uuid language sql immutable as $$ select ('00000000-0000-4000-8000-0000000000' || who)::uuid $$;
create function pg_temp.refused(statement text) returns boolean language plpgsql as $$
declare n integer;
begin
    execute statement;
    get diagnostics n = row_count;
    return n = 0;
exception when insufficient_privilege or check_violation then return true;
end $$;
create function pg_temp.expect(ok boolean, what text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'Failed: %', what; end if; end $$;

-- 21 and 22 are friends, 21 and 23 are friends, and 24 is a stranger.
insert into auth.users (id, email) select pg_temp.id(n::text), n || '@atlas.invalid' from generate_series(21, 24) n;
insert into public.friendships (from_user, to_user, status) values (pg_temp.id('21'), pg_temp.id('22'), 'accepted'), (pg_temp.id('23'), pg_temp.id('21'), 'accepted');
insert into public.workouts (id, user_id, workout_type, started_at, duration_seconds) values
    ('00000000-0000-4000-8000-000000000a21', pg_temp.id('21'), 'lift', now() - interval '1 hour', 3600),
    (gen_random_uuid(), pg_temp.id('22'), 'run', now() - interval '20 days', 14400), (gen_random_uuid(), pg_temp.id('22'), 'run', now() - interval '2 hours', 7200);

-- 1. Challenges
select pg_temp.me('21');
insert into public.challenges (id, title, metric, starts_at, ends_at) values
    ('00000000-0000-4000-8000-000000000c21', 'Week', 'minutes', now() - interval '3 days', now() + interval '4 days'),
    ('00000000-0000-4000-8000-000000000c22', 'Share', 'shareOfUsualWeek', now() - interval '3 days', now() + interval '4 days');
insert into public.challenge_members (challenge_id, user_id, status) select id, pg_temp.id('21'), 'joined' from public.challenges;
insert into public.challenge_members (challenge_id, user_id) select id, pg_temp.id('22') from public.challenges;
select pg_temp.expect(pg_temp.refused($$insert into public.challenge_members (challenge_id, user_id) values ('00000000-0000-4000-8000-000000000c21', pg_temp.id('24'))$$), 'inviting a stranger');
select pg_temp.expect(pg_temp.refused($$insert into public.challenge_members (challenge_id, user_id, status) values ('00000000-0000-4000-8000-000000000c21', pg_temp.id('23'), 'joined')$$), 'joining for someone else');
select pg_temp.expect((select count(*) from public.challenge_board('00000000-0000-4000-8000-000000000c21')) = 1, 'an invited person is on the board');
select pg_temp.me('22');
select pg_temp.expect(pg_temp.refused($$select * from public.challenge_board('00000000-0000-4000-8000-000000000c21')$$), 'results before joining');
update public.challenge_members set status = 'joined' where user_id = pg_temp.id('22');
select pg_temp.expect((select value from public.challenge_board('00000000-0000-4000-8000-000000000c21') where user_id = pg_temp.id('22')) = 120, 'wrong minutes');
-- 240 minutes in four weeks are 60 a week, and 120 is twice that. Someone without training before has no value.
select pg_temp.expect((select value from public.challenge_board('00000000-0000-4000-8000-000000000c22') where user_id = pg_temp.id('22')) = 2, 'wrong share of the usual week');
select pg_temp.expect((select value from public.challenge_board('00000000-0000-4000-8000-000000000c22') where user_id = pg_temp.id('21')) is null, 'a share without a usual week');
do $$ declare who text; begin
    foreach who in array array['23', '24', 'anon'] loop
        perform pg_temp.me(who);
        perform pg_temp.expect(pg_temp.refused('select * from public.challenges') and pg_temp.refused('select * from public.challenge_members')
            and pg_temp.refused($q$select * from public.challenge_board('00000000-0000-4000-8000-000000000c21')$q$), who || ' reads a challenge');
    end loop;
end $$;

-- 2. Stories and reactions
select pg_temp.me('21');
insert into public.stories (id, image_path, caption) values ('00000000-0000-4000-8000-000000000521', '00000000-0000-4000-8000-000000000021/a.png', 'Done');
insert into public.stories (id, image_path, created_at, expires_at) values ('00000000-0000-4000-8000-000000000522', '00000000-0000-4000-8000-000000000021/b.png', now() - interval '2 days', now() - interval '1 day');
select pg_temp.expect(pg_temp.refused($$insert into public.stories (id, image_path) values (gen_random_uuid(), '00000000-0000-4000-8000-000000000022/a.png')$$), 'a story from another folder');
select pg_temp.expect(pg_temp.refused($$insert into public.stories (id, image_path) values (gen_random_uuid(), '00000000-0000-4000-8000-000000000021/../22/a.png')$$), 'a story path that climbs out');
select pg_temp.expect((select count(*) from public.stories) = 2, 'the owner lost an old story');
select pg_temp.me('22');
select pg_temp.expect((select count(*) from public.stories) = 1, 'a friend sees the wrong stories');
insert into public.reactions (item_kind, item_id, kind) values ('story', '00000000-0000-4000-8000-000000000521', 'fire');
select pg_temp.expect(pg_temp.refused($$insert into public.reactions (item_kind, item_id, kind) values ('workout', '00000000-0000-4000-8000-000000000a21', 'fire')$$), 'a reaction to a hidden workout');
select pg_temp.expect(pg_temp.refused('delete from public.stories'), 'deleting a friend''s story');
do $$ declare who text; begin
    foreach who in array array['24', 'anon'] loop
        perform pg_temp.me(who);
        perform pg_temp.expect(pg_temp.refused('select * from public.stories') and pg_temp.refused('select * from public.reactions')
            and pg_temp.refused($q$insert into public.reactions (item_kind, item_id, kind) values ('story', '00000000-0000-4000-8000-000000000521', 'fire')$q$), who || ' sees a story');
    end loop;
end $$;

-- 3. Invites and nudges
reset role;
insert into vault.decrypted_secrets (name, decrypted_secret) values ('friend_activity_webhook_url', 'http://atlas.invalid/nudge'), ('friend_activity_webhook_secret', 'local');
select pg_temp.me('21');
insert into public.session_invites (id, guest_id, discipline, starts_at) values ('00000000-0000-4000-8000-000000000621', pg_temp.id('22'), 'bouldering', now() + interval '1 day');
select pg_temp.expect(pg_temp.refused($$insert into public.session_invites (id, guest_id, discipline, starts_at) values (gen_random_uuid(), pg_temp.id('24'), 'bouldering', now() + interval '1 day')$$), 'inviting a stranger to climb');
select pg_temp.expect(pg_temp.refused($$update public.session_invites set status = 'accepted'$$), 'the host accepts for the guest');
select pg_temp.expect(public.send_nudge(pg_temp.id('22'), 'climb') and not public.send_nudge(pg_temp.id('22'), 'climb') and public.send_nudge(pg_temp.id('23'), 'rest'), 'the nudge limit');
reset role;
select pg_temp.expect((select count(*) = 2 and bool_and(headers->>'x-webhook-secret' = 'local' and body->>'userId' = pg_temp.id('21')::text) from net.sent
    where url = 'http://atlas.invalid/nudge' and body->>'activityType' = 'nudge'), 'the alert for a nudge');
select pg_temp.me('21');
select pg_temp.expect(pg_temp.refused($$select public.send_nudge(pg_temp.id('24'), 'train')$$), 'nudging a stranger');
select pg_temp.expect(pg_temp.refused($$insert into public.nudges (from_user, to_user, kind) values (pg_temp.id('21'), pg_temp.id('22'), 'run')$$), 'a nudge around the limit');
select pg_temp.me('22');
select pg_temp.expect(not pg_temp.refused($$update public.session_invites set status = 'accepted'$$), 'the guest can''t accept');

-- 4. A block closes everything in both directions
insert into public.blocked_people (blocked_id) values (pg_temp.id('21'));
select pg_temp.expect(pg_temp.refused('select * from public.stories') and pg_temp.refused($$select * from public.friendships$$), 'a blocked person''s story');
select pg_temp.me('21');
select pg_temp.expect(pg_temp.refused('select * from public.blocked_people'), 'someone reads who blocked them');
select pg_temp.expect(pg_temp.refused($$insert into public.friendships (from_user, to_user, status) values (pg_temp.id('21'), pg_temp.id('22'), 'pending')$$), 'a blocked person asks again');
select pg_temp.expect(pg_temp.refused($$select public.send_nudge(pg_temp.id('22'), 'run')$$), 'a blocked person nudges');
insert into public.content_reports (subject_id, kind, reason) values (pg_temp.id('22'), 'story', 'spam');
select pg_temp.expect(pg_temp.refused('select * from public.content_reports'), 'reading reports');

-- 5. Wearable tokens never reach the app
reset role; select set_config('request.jwt.claims', '', true);
insert into public.wearable_connections (user_id, provider, provider_user, access_token, refresh_token, expires_at, scopes) values (pg_temp.id('21'), 'whoop', '9', 'a', 'b', now(), 'offline');
insert into public.wearable_days (user_id, provider, day, hrv_rmssd_ms) values (pg_temp.id('21'), 'whoop', current_date, 80);
select pg_temp.expect(public.lock_wearable_refresh(pg_temp.id('21'), 'whoop') and not public.lock_wearable_refresh(pg_temp.id('21'), 'whoop'), 'two refreshes at once');
select pg_temp.me('21');
select pg_temp.expect((select count(*) from (select user_id, status from public.wearable_connections) c) = 1 and (select count(*) from public.wearable_days) = 1, 'the owner can''t see the connection');
select pg_temp.expect(pg_temp.refused('select access_token from public.wearable_connections') and pg_temp.refused('select * from public.wearable_connections'), 'a token is readable');
select pg_temp.expect(pg_temp.refused($$insert into public.wearable_days (user_id, provider, day) values (pg_temp.id('21'), 'whoop', current_date - 1)$$), 'the app invents a wearable day');
select pg_temp.expect(pg_temp.refused($$select public.lock_wearable_refresh(pg_temp.id('21'), 'whoop')$$), 'the app takes the refresh lock');
do $$ declare who text; name text; begin
    foreach who in array array['22', '24', 'anon'] loop
        perform pg_temp.me(who);
        foreach name in array array['wearable_days', 'wearable_workouts', 'wearable_events', 'wearable_states'] loop
            perform pg_temp.expect(pg_temp.refused('select * from public.' || name), who || ' reads ' || name);
        end loop;
    end loop;
end $$;

select pg_temp.expect(pg_temp.refused($$select public.count_ai_request(pg_temp.id('21'))$$), 'the app changes its own AI count');

-- 6. Deleting an account leaves nothing behind
reset role; select set_config('request.jwt.claims', '', true);
select pg_temp.expect(public.count_ai_request(pg_temp.id('21')) = 1 and public.count_ai_request(pg_temp.id('21')) = 2, 'the AI count');
insert into public.wearable_events (provider, trace_id, kind, item_id, provider_user) values ('whoop', 't', 'sleep.updated', 's', '9');
delete from auth.users where id = pg_temp.id('21');
do $$ declare name text; col text; n bigint; begin
    for name, col in select table_name, column_name from information_schema.columns
        where table_schema = 'public' and data_type = 'uuid' and column_name in ('user_id', 'owner_id', 'viewer_id', 'athlete_id', 'author_id', 'coach_id', 'creator_id', 'host_id', 'guest_id', 'from_user', 'to_user', 'blocker_id', 'blocked_id', 'reporter_id', 'subject_id') loop
        execute format('select count(*) from public.%I where %I = $1', name, col) into n using pg_temp.id('21');
        if n > 0 then raise exception 'Deleted account left rows in %.%', name, col; end if;
    end loop;
    if exists (select from public.wearable_events) then raise exception 'WHOOP events stayed'; end if;
end $$;
rollback;
