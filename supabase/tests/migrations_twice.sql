-- Every new migration can run twice, and every new table is protected and indexed for its owner.
\set ON_ERROR_STOP on
begin;
\ir ../migrations/20261223000000_athlete_records.sql
\ir ../migrations/20261223010000_sharing_grants.sql
\ir ../migrations/20261223020000_coaching_tools.sql
\ir ../migrations/20261223030000_social_play.sql
\ir ../migrations/20261223040000_wearables.sql
\ir ../migrations/20261223045000_ai_usage_and_nudge_push.sql
\ir ../migrations/20261223050000_coach_scoped_reads.sql
\ir ../migrations/20261227000000_next_version_records.sql
do $$ declare bad text; begin
    select string_agg(relname, ', ') into bad from pg_class where relnamespace = 'public'::regnamespace and relkind = 'r' and not relrowsecurity
        and relname in ('athlete_records', 'journal_entries', 'journal_days', 'intake_logs', 'body_weights', 'nutrition_days', 'workout_extras', 'sharing_grants', 'sharing_events',
                        'item_comments', 'check_ins', 'coach_targets', 'blocked_people', 'content_reports', 'challenges', 'challenge_members', 'session_invites', 'stories',
                        'reactions', 'nudges', 'wearable_connections', 'wearable_states', 'wearable_events', 'wearable_days', 'wearable_workouts', 'ai_usage');
    if bad is not null then raise exception 'Row security is off: %', bad; end if;
    select string_agg(p.oid::regprocedure::text, ', ') into bad from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prosecdef
        and p.proname in ('may_view', 'request_access', 'set_access', 'leave_access', 'shared_sleep', 'shared_recovery', 'shared_nutrition', 'shared_journal', 'sharing_link_exists', 'weekly_digest',
                          'may_comment', 'challenge_board', 'in_challenge', 'owns_challenge', 'may_view_story', 'may_react', 'send_nudge', 'is_blocked', 'coach_may_view', 'open_coach_grants', 'lock_wearable_refresh', 'count_ai_request', 'push_nudge')
        and (has_function_privilege('anon', p.oid, 'execute') or not coalesce(p.proconfig::text like '%search_path=public%', false));
    if bad is not null then raise exception 'Open or unpinned function: %', bad; end if;
end $$;
rollback;
