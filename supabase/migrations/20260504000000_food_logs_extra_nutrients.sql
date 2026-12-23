-- Store optional per-item nutrients used by nutrition scoring and meal chips.

alter table public.food_logs
  add column if not exists sugar_g double precision null,
  add column if not exists sodium_mg double precision null,
  add column if not exists saturated_fat_g double precision null;

do $$
begin
  perform pg_notify('pgrst', 'reload schema');
exception
  when others then
    -- Keep migration non-blocking if notify is unavailable.
    raise notice 'pgrst schema reload notify skipped: %', SQLERRM;
end
$$;
