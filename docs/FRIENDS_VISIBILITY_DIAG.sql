-- Friends Visibility Diagnostic Queries
-- Run these in Supabase SQL Editor as an authenticated user to diagnose friends visibility issues
-- Date: 2027-01-22

-- =============================================================================
-- Step 1: Identify the current user
-- =============================================================================
select auth.uid() as me;

-- =============================================================================
-- Step 2: Check if user has edges in the friends table
-- =============================================================================
select count(*) as edges_count
from public.friends
where auth.uid() in (user_a, user_b);

-- Show actual friend edges
select id, user_a, user_b, created_at
from public.friends
where auth.uid() in (user_a, user_b)
order by created_at desc
limit 10;

-- =============================================================================
-- Step 3: Check friend_summaries view returns rows
-- =============================================================================
select count(*) as summaries_count
from public.friend_summaries;

-- Show friend summaries data
select * from public.friend_summaries limit 10;

-- =============================================================================
-- Step 4: Check if profiles RLS blocks friend username access
-- =============================================================================
-- This query tests if we can read friend profiles through the view
select p.id, p.username
from public.profiles p
where p.id in (
  select friend_id from public.friend_summaries
)
limit 10;

-- =============================================================================
-- Step 5: Check RLS policies on profiles table
-- =============================================================================
select schemaname, tablename, policyname, cmd, qual, with_check
from pg_policies
where schemaname = 'public' and tablename = 'profiles'
order by policyname;

-- =============================================================================
-- Step 6: Check if is_friend function exists and works
-- =============================================================================
-- Test the is_friend function (should return true for actual friends)
select
  f.user_a,
  f.user_b,
  public.is_friend(f.user_a, f.user_b) as is_friend_a_b,
  public.is_friend(f.user_b, f.user_a) as is_friend_b_a
from public.friends f
where auth.uid() in (f.user_a, f.user_b)
limit 5;

-- =============================================================================
-- Step 7: Check friend_summaries view definition
-- =============================================================================
select pg_get_viewdef('public.friend_summaries'::regclass, true) as view_definition;

-- =============================================================================
-- Step 8: Check workout_sessions data for friends
-- =============================================================================
-- See if friends have workout data that should appear in summaries
select
  ws.user_id,
  count(*) as session_count,
  max(ws.ended_at) as last_workout_at,
  count(*) filter (where ws.ended_at >= now() - interval '7 days') as workouts_7d
from public.workout_sessions ws
where ws.user_id in (
  select case when user_a = auth.uid() then user_b else user_a end
  from public.friends
  where auth.uid() in (user_a, user_b)
)
and ws.ended_at is not null
and ws.deleted_at is null
group by ws.user_id;

-- =============================================================================
-- Step 9: Test leaderboard RPC
-- =============================================================================
select * from public.get_friends_leaderboard('volume', 7);

-- =============================================================================
-- Step 10: Check friend_requests for pending/accepted
-- =============================================================================
select id, from_user, to_user, status, created_at
from public.friend_requests
where auth.uid() in (from_user, to_user)
order by created_at desc
limit 10;
