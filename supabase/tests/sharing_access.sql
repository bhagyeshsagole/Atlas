-- Tries to read and change what the caller shouldn't. Runs on the local database only.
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
-- True when the statement is refused or changes nothing.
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
create function pg_temp.rows(query text) returns bigint language plpgsql as $$
declare n bigint;
begin execute 'select count(*) from (' || query || ') q' into n; return n; end $$;

-- 11 is the athlete, 12 a friend, 13 a coach, 14 a stranger and 15 another coach.
insert into auth.users (id, email) select pg_temp.id(n::text), n || '@atlas.invalid' from generate_series(11, 15) n;
insert into public.profiles (id, email, role) select pg_temp.id(n::text), n || '@atlas.invalid', case when n in (13, 15) then 'coach' else 'athlete' end from generate_series(11, 15) n
    on conflict (id) do nothing;
insert into public.friendships (from_user, to_user, status) values (pg_temp.id('11'), pg_temp.id('12'), 'accepted');
insert into public.coach_athlete_relationships (coach_id, athlete_id, status) values (pg_temp.id('13'), pg_temp.id('11'), 'active'), (pg_temp.id('15'), pg_temp.id('14'), 'active');
insert into public.health_metrics (user_id, date, readiness_score, sleep_hours, hrv_ms, resting_heart_rate) values
    (pg_temp.id('11'), current_date, 'green', 7.5, 62, 51), (pg_temp.id('11'), current_date - 1, 'yellow', null, null, null);
insert into public.workouts (id, user_id, workout_type, started_at, duration_seconds) values
    ('00000000-0000-4000-8000-000000000a01', pg_temp.id('11'), 'lift', now() - interval '1 hour', 3600), ('00000000-0000-4000-8000-000000000a04', pg_temp.id('14'), 'run', now() - interval '1 hour', 1800);
insert into public.exercises (id, name, muscle_group, category, is_default) values ('00000000-0000-4000-8000-000000000e01', 'Test squat', 'quads', 'compound', true);
insert into public.workout_sets (id, workout_id, exercise_id, set_number, weight_kg, reps, is_warmup) values
    ('00000000-0000-4000-8000-000000000b01', '00000000-0000-4000-8000-000000000a01', '00000000-0000-4000-8000-000000000e01', 1, 100, 5, false);
insert into public.climbing_logs (workout_id, user_id, grade_system, grade, attempts, result) values ('00000000-0000-4000-8000-000000000a01', pg_temp.id('11'), 'v_scale', 'V5', 3, 'send');
insert into public.food_logs (id, user_id, meal_type, description, calories, protein_g, logged_at) values ('00000000-0000-4000-8000-000000000c01', pg_temp.id('11'), 'lunch', 'Rice', 600, 40, now());

-- 1. Private records ----------------------------------------------------------------
select pg_temp.me('11');
insert into public.athlete_records (id, kind, payload) values ('00000000-0000-4000-8000-000000000d01', 'race', '{"name":"10K"}');
insert into public.journal_entries (id, day, tag, note) values (gen_random_uuid(), current_date, 'alcohol', 'private note');
insert into public.body_weights (id, day, kg) values (gen_random_uuid(), current_date, 80);
insert into public.intake_logs (id, kind, amount, logged_at) values (gen_random_uuid(), 'caffeine', 200, now());
insert into public.workout_extras (workout_id, effort) values ('00000000-0000-4000-8000-000000000a01', 8);
select pg_temp.expect(pg_temp.refused($$insert into public.workout_extras (workout_id, effort) values ('00000000-0000-4000-8000-000000000a04', 8)$$), 'extras for another athlete''s workout');
select pg_temp.expect(pg_temp.refused($$insert into public.athlete_records (id, user_id, kind, payload) values (gen_random_uuid(), pg_temp.id('12'), 'race', '{}')$$), 'record for another account');
-- An older edit from a second phone loses and a newer one wins.
update public.athlete_records set payload = '{"name":"Old"}', edited_at = now() - interval '1 day' where id = '00000000-0000-4000-8000-000000000d01';
select pg_temp.expect((select payload ->> 'name' from public.athlete_records) = '10K', 'an older edit replaced a newer one');
update public.athlete_records set payload = '{"name":"New"}', edited_at = now() + interval '9 years' where id = '00000000-0000-4000-8000-000000000d01';
select pg_temp.expect((select payload ->> 'name' = 'New' and edited_at <= now() from public.athlete_records), 'a wrong clock was kept');
do $$ declare who text; name text; begin
    foreach who in array array['12', '13', '14', '15', 'anon'] loop
        perform pg_temp.me(who);
        foreach name in array array['athlete_records', 'journal_entries', 'journal_days', 'intake_logs', 'body_weights', 'nutrition_days', 'workout_extras', 'sharing_events'] loop
            -- 14 has a coach too, and reads only the log of their own sharing.
            perform pg_temp.expect(pg_temp.refused('select * from public.' || name || case when name = 'sharing_events' and who <> 'anon' then ' where owner_id <> auth.uid()' else '' end), who || ' reads ' || name);
        end loop;
    end loop;
end $$;

-- 2. Nothing is open before an approval ------------------------------------------------
do $$ declare who text; begin
    foreach who in array array['12', '13', '14', '15', 'anon'] loop
        perform pg_temp.me(who);
        perform pg_temp.expect(pg_temp.refused($q$select * from public.shared_sleep(pg_temp.id('11'))$q$), who || ' reads sleep');
        perform pg_temp.expect(pg_temp.refused($q$select * from public.shared_recovery(pg_temp.id('11'))$q$), who || ' reads recovery');
        -- 13 is the athlete's coach. Accepting a coach opens training and meals. Single climbs and health need a yes.
        perform pg_temp.expect(pg_temp.refused($q$select * from public.shared_nutrition(pg_temp.id('11'))$q$) = (who <> '13'), who || ' reads nutrition');
        perform pg_temp.expect(pg_temp.refused($q$select * from public.shared_journal(pg_temp.id('11'))$q$), who || ' reads the journal');
        perform pg_temp.expect(pg_temp.refused($q$select * from public.climbing_logs$q$), who || ' reads climbs');
    end loop;
end $$;

-- 3. Asking, approving and revoking ----------------------------------------------------
select pg_temp.me('14');
select pg_temp.expect(pg_temp.refused($$select public.request_access(pg_temp.id('11'), 'friend', '{sleep_summary}')$$), 'a stranger asks');
select pg_temp.me('15');
select pg_temp.expect(pg_temp.refused($$select public.request_access(pg_temp.id('11'), 'coach', '{sleep_summary}')$$), 'another athlete''s coach asks');
select pg_temp.me('12');
select pg_temp.expect(pg_temp.refused($$select public.request_access(pg_temp.id('11'), 'coach', '{sleep_summary}')$$), 'a friend asks as a coach');
select pg_temp.expect(public.request_access(pg_temp.id('11'), 'friend', '{sleep_summary,workouts}') = 2, 'a friend asks');
select pg_temp.expect(not public.may_view(pg_temp.id('11'), 'sleep_summary'), 'a request opened access');
select pg_temp.expect(pg_temp.refused($$update public.sharing_grants set status = 'approved'$$), 'a viewer approves their own request');
select pg_temp.expect(pg_temp.refused($$insert into public.sharing_grants (owner_id, viewer_id, role, metric, status) values (pg_temp.id('11'), pg_temp.id('12'), 'friend', 'body_metrics', 'approved')$$), 'a viewer writes a grant');
select public.set_access(pg_temp.id('11'), 'friend', '{sleep_summary}');
select pg_temp.expect(not public.may_view(pg_temp.id('11'), 'sleep_summary'), 'a viewer approved through their own sharing');
select pg_temp.me('11');
select public.set_access(pg_temp.id('12'), 'friend', '{sleep_summary}');
select pg_temp.me('12');
select pg_temp.expect(pg_temp.rows($$select * from public.shared_sleep(pg_temp.id('11'))$$) = 1, 'approved sleep is missing');
select pg_temp.expect(pg_temp.refused($$select * from public.shared_recovery(pg_temp.id('11'))$$), 'sleep opened recovery');
select pg_temp.expect(pg_temp.refused($$select * from public.health_metrics$$), 'sleep opened the health row');
select pg_temp.expect(pg_temp.refused($$select * from public.workout_sets$$), 'an open request opened sets');
select pg_temp.me('14');
select pg_temp.expect(pg_temp.refused($$select * from public.shared_sleep(pg_temp.id('11'))$$) and pg_temp.refused('select * from public.sharing_grants where owner_id <> auth.uid()'), 'a stranger uses the grant');
-- The workouts request was left out, so it is declined and can't be repeated at once.
select pg_temp.me('12');
select pg_temp.expect((select status from public.sharing_grants where owner_id = pg_temp.id('11') and metric = 'workouts') = 'declined', 'the left out request is still open');
select pg_temp.expect(public.request_access(pg_temp.id('11'), 'friend', '{workouts}') = 0, 'a declined request came straight back');
select pg_temp.me('11');
select public.set_access(pg_temp.id('12'), 'friend', '{}');
select pg_temp.expect((select count(*) from public.sharing_events where viewer_id = pg_temp.id('12') and owner_id = pg_temp.id('11')) >= 4, 'the history is incomplete');
select pg_temp.me('12');
select pg_temp.expect(pg_temp.refused($$select * from public.shared_sleep(pg_temp.id('11'))$$), 'a revoked viewer still reads');

-- 4. A coach sees each part on its own -------------------------------------------------
select pg_temp.me('11');
select public.set_access(pg_temp.id('13'), 'coach', '{workouts,recovery_summary,journal_tags}');
select pg_temp.me('13');
select pg_temp.expect(pg_temp.rows($$select * from public.shared_recovery(pg_temp.id('11'))$$) = 1, 'a day without a measurement was shared as recovery');
select pg_temp.expect(pg_temp.rows($$select * from public.shared_journal(pg_temp.id('11'))$$) = 1, 'approved tags are missing');
select pg_temp.expect(pg_temp.refused('select * from public.journal_entries'), 'tags opened the notes');
select pg_temp.expect(pg_temp.refused('select * from public.climbing_logs') and pg_temp.refused('select * from public.body_weights'), 'a part without approval');
select pg_temp.expect(pg_temp.refused('select * from public.health_metrics') and pg_temp.refused('select * from public.food_logs'), 'a coach reads rows without approval');
do $$ declare week jsonb := public.weekly_digest(pg_temp.id('11'), date_trunc('week', now())::date); begin
    perform pg_temp.expect(week -> 'training' ->> 'sessions' is not null and week -> 'nutrition' = 'null' and week -> 'sleep' = 'null' and week -> 'recovery' <> 'null', 'the weekly summary has the wrong parts');
end $$;
select pg_temp.me('15');
select pg_temp.expect(pg_temp.refused($$select public.weekly_digest(pg_temp.id('11'), date_trunc('week', now())::date)$$), 'another coach reads the weekly summary');

-- 5. Comments, check-ins and targets ---------------------------------------------------
select pg_temp.me('13');
insert into public.item_comments (id, athlete_id, anchor, anchor_id, body) values ('00000000-0000-4000-8000-000000000f01', pg_temp.id('11'), 'set', '00000000-0000-4000-8000-000000000b01', 'Slower on the way down');
select pg_temp.expect(pg_temp.refused($$insert into public.item_comments (id, athlete_id, anchor, anchor_id, body) values (gen_random_uuid(), pg_temp.id('11'), 'meal', '00000000-0000-4000-8000-000000000c01', 'x')$$), 'a comment on a hidden meal');
select pg_temp.expect(pg_temp.refused($$insert into public.item_comments (id, athlete_id, anchor, anchor_id, body) values (gen_random_uuid(), pg_temp.id('11'), 'workout', '00000000-0000-4000-8000-000000000a04', 'x')$$), 'a comment on someone else''s workout');
select pg_temp.expect(pg_temp.refused($$insert into public.item_comments (id, athlete_id, author_id, anchor, anchor_id, body) values (gen_random_uuid(), pg_temp.id('11'), pg_temp.id('11'), 'set', '00000000-0000-4000-8000-000000000b01', 'x')$$), 'a comment as the athlete');
select pg_temp.expect(pg_temp.refused($$update public.item_comments set read_at = now()$$), 'the writer marks it read');
insert into public.coach_targets (id, athlete_id, kind, payload) values ('00000000-0000-4000-8000-000000000f02', pg_temp.id('11'), 'nutrition', '{"kcal":2600}');
select pg_temp.expect(pg_temp.refused($$update public.coach_targets set status = 'accepted'$$), 'the coach accepts for the athlete');
select pg_temp.expect(pg_temp.refused($$insert into public.coach_targets (id, athlete_id, kind, payload) values (gen_random_uuid(), pg_temp.id('14'), 'nutrition', '{}')$$), 'a target for another athlete');
do $$ declare who text; begin
    foreach who in array array['12', '14', '15', 'anon'] loop
        perform pg_temp.me(who);
        perform pg_temp.expect(pg_temp.refused('select * from public.item_comments') and pg_temp.refused('select * from public.coach_targets'), who || ' reads coaching');
    end loop;
end $$;
select pg_temp.me('11');
select pg_temp.expect(not pg_temp.refused($$update public.item_comments set read_at = now()$$) and not pg_temp.refused($$update public.coach_targets set status = 'accepted', answered_at = now()$$), 'the athlete can''t answer');
select pg_temp.expect(pg_temp.refused($$update public.item_comments set body = 'changed'$$), 'the athlete rewrites a comment');
insert into public.check_ins (id, coach_id, week_start, energy, wins) values ('00000000-0000-4000-8000-000000000f03', pg_temp.id('13'), date_trunc('week', now())::date, 4, 'Slept well');
select pg_temp.expect(pg_temp.refused($$insert into public.check_ins (id, coach_id, week_start) values (gen_random_uuid(), pg_temp.id('15'), date_trunc('week', now())::date)$$), 'a check-in to someone else''s coach');
select pg_temp.expect(pg_temp.refused($$update public.check_ins set reply = 'Great'$$), 'the athlete writes the reply');
select pg_temp.me('13');
select pg_temp.expect(pg_temp.refused($$update public.check_ins set energy = 1$$), 'the coach changes an answer');
select pg_temp.expect(pg_temp.refused($$update public.check_ins set week_start = week_start - 7$$), 'a check-in moved to another week');
select pg_temp.expect(not pg_temp.refused($$update public.check_ins set reply = 'Great'$$), 'the coach can''t reply');
select pg_temp.me('11');
select pg_temp.expect(pg_temp.refused($$update public.check_ins set energy = 1$$), 'an answered check-in changed');

-- 6. A pause closes access and keeps the choice. Ending coaching closes it for good. -------
reset role; select set_config('request.jwt.claims', '', true);
update public.coach_athlete_relationships set status = 'paused' where athlete_id = pg_temp.id('11');
select pg_temp.me('13');
select pg_temp.expect(pg_temp.refused($$select * from public.shared_recovery(pg_temp.id('11'))$$) and pg_temp.refused('select * from public.workout_sets'), 'a paused coach still reads');
select pg_temp.expect(pg_temp.refused($$select public.weekly_digest(pg_temp.id('11'), date_trunc('week', now())::date)$$), 'a paused coach reads the weekly summary');
reset role; select set_config('request.jwt.claims', '', true);
update public.coach_athlete_relationships set status = 'active' where athlete_id = pg_temp.id('11');
select pg_temp.me('13');
select pg_temp.expect(public.may_view(pg_temp.id('11'), 'workouts'), 'access did not come back after the pause');
select pg_temp.me('11');
update public.coach_athlete_relationships set status = 'ended' where athlete_id = pg_temp.id('11');
select pg_temp.me('13');
select pg_temp.expect(pg_temp.refused($$select * from public.shared_recovery(pg_temp.id('11'))$$) and pg_temp.refused('select * from public.workout_sets') and pg_temp.refused('select * from public.check_ins'), 'a former coach still reads');
select pg_temp.expect(pg_temp.refused($$insert into public.item_comments (id, athlete_id, anchor, anchor_day, body) values (gen_random_uuid(), pg_temp.id('11'), 'day', current_date, 'x')$$), 'a former coach comments');
reset role; select set_config('request.jwt.claims', '', true);
update public.coach_athlete_relationships set status = 'active' where athlete_id = pg_temp.id('11');
select pg_temp.me('13');
select pg_temp.expect(public.may_view(pg_temp.id('11'), 'workouts') and not public.may_view(pg_temp.id('11'), 'recovery_summary') and not public.may_view(pg_temp.id('11'), 'journal_tags'), 'coaching again has to open training and nothing about health');
reset role; select set_config('request.jwt.claims', '', true);
rollback;
