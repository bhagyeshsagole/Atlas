-- Add workout session detail text and enforce routine ownership idempotency.

alter table if exists public.workout_sessions
  add column if not exists detail_text text;

update public.workout_sessions
  set local_id = coalesce(nullif(local_id, ''), id::text);
alter table if exists public.workout_sessions
  alter column local_id set not null;

update public.session_exercises
  set local_id = coalesce(nullif(local_id, ''), id::text);
alter table if exists public.session_exercises
  alter column local_id set not null;

update public.session_sets
  set local_id = coalesce(nullif(local_id, ''), id::text);
alter table if exists public.session_sets
  alter column local_id set not null;

update public.routines
  set local_id = coalesce(nullif(local_id, ''), id::text),
      user_id = coalesce(user_id, owner_user_id);

alter table if exists public.routines
  alter column local_id set not null,
  alter column user_id set not null;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'routines_owner_local_id_unique'
  ) then
    alter table public.routines
      add constraint routines_owner_local_id_unique unique (owner_user_id, local_id);
  end if;
end$$;

select pg_notify('pgrst', 'reload schema');
