-- A friend's sleep has been empty on their profile since 20260715030000 closed health_metrics to friends.
-- That table also holds heart rate and HRV, so it stays closed. This returns the date and the hours only,
-- under the same rule as the shared feed: accepted friends who both share sleep.

create or replace function public.friend_sleep(target uuid)
returns table (date date, sleep_hours double precision)
language sql
security definer
stable
set search_path = public
as $$
  select hm.date, hm.sleep_hours
  from public.health_metrics hm
  where hm.user_id = target
    and hm.sleep_hours is not null
    and public.are_friends(auth.uid(), target)
    and public.mutually_shares(target, 'sleep')
  order by hm.date desc
  limit 7;
$$;

revoke all on function public.friend_sleep(uuid) from public, anon;
grant execute on function public.friend_sleep(uuid) to authenticated;
