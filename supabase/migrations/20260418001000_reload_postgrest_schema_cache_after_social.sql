-- Force PostgREST to refresh schema cache after social tables migration.
-- This resolves stale-cache errors like:
--   "Could not find the table 'public.usernames' in the schema cache"

do $$
begin
  perform pg_notify('pgrst', 'reload schema');
exception
  when others then
    -- Keep migration non-blocking if notify is unavailable.
    raise notice 'pgrst schema reload notify skipped: %', SQLERRM;
end
$$;
