-- Friends diagnostics (paste into Supabase SQL editor)

select * from public.friend_summaries;

-- Pending requests to me
select * from public.friend_requests
where to_user = auth.uid() and status = 'pending';

-- Pending requests from me
select * from public.friend_requests
where from_user = auth.uid() and status = 'pending';

-- Raw friends edges
select * from public.friends
where auth.uid() in (user_a, user_b);

-- Triggers on auth.users (should be empty or safe)
select trigger_name, action_timing, event_manipulation, action_statement
from information_schema.triggers
where event_object_schema = 'auth'
  and event_object_table = 'users';
