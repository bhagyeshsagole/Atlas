-- Smoke queries for friend detail RPCs
-- Replace <friend_uuid> with a real friend id

select * from public.get_friend_recent_sessions('<friend_uuid>'::uuid, 5, 28);
select * from public.get_friend_compare('<friend_uuid>'::uuid, 28);
