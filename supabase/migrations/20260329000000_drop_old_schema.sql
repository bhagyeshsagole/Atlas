-- ============================================================
-- Drop Old Schema (pre-rebuild)
-- Migration: 20260329_000_drop_old_schema
-- Wipes all tables, functions, triggers, and types from the
-- previous codebase before applying the new Atlas schema.
-- ============================================================

-- Drop views first
drop view if exists public.friend_summaries cascade;
drop view if exists public.profiles_public_lookup cascade;

-- Drop functions (RPCs)
drop function if exists public.get_friend_compare cascade;
drop function if exists public.get_friend_recent_sessions cascade;
drop function if exists public.get_friends_leaderboard cascade;
drop function if exists public.lookup_profile_by_email cascade;
drop function if exists public.lookup_profile_by_username cascade;
drop function if exists public.respond_friend_request cascade;
drop function if exists public.send_friend_request_by_username cascade;
drop function if exists public.send_friend_request_to_username cascade;
drop function if exists public.upsert_workout_session cascade;
drop function if exists public._volume_kg cascade;
drop function if exists public._friends_pair cascade;
drop function if exists public.handle_new_user cascade;
drop function if exists public.set_updated_at cascade;

-- Drop tables (cascade handles FK dependencies)
drop table if exists public.set_logs cascade;
drop table if exists public.session_set_tags cascade;
drop table if exists public.session_sets cascade;
drop table if exists public.session_exercises cascade;
drop table if exists public.workout_sessions cascade;
drop table if exists public.workout_sessions_cloud cascade;
drop table if exists public.routine_exercises cascade;
drop table if exists public.routines cascade;
drop table if exists public.exercise_notes cascade;
drop table if exists public.friend_requests cascade;
drop table if exists public.friendships cascade;
drop table if exists public.friends cascade;
drop table if exists public.profiles cascade;

-- Drop any remaining types
drop type if exists public.workout_type cascade;
drop type if exists public.muscle_group cascade;
