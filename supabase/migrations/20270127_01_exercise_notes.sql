-- Migration: Exercise notes table for global per-exercise user notes
-- Date: 2027-01-27

create table if not exists public.exercise_notes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  local_id text not null,
  exercise_key text not null,
  display_name text not null default '',
  note_text text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz null,
  unique(user_id, exercise_key),
  unique(user_id, local_id)
);

create index if not exists idx_exercise_notes_user_updated_at on public.exercise_notes(user_id, updated_at desc);

-- Trigger to keep updated_at fresh
drop trigger if exists exercise_notes_set_updated_at on public.exercise_notes;
create trigger exercise_notes_set_updated_at
before update on public.exercise_notes
for each row execute function public.set_updated_at();

alter table public.exercise_notes enable row level security;

do $$
begin
  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'exercise_notes' and policyname = 'exercise_notes_select_owner'
  ) then
    create policy exercise_notes_select_owner on public.exercise_notes
      for select using (user_id = auth.uid());
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'exercise_notes' and policyname = 'exercise_notes_insert_owner'
  ) then
    create policy exercise_notes_insert_owner on public.exercise_notes
      for insert with check (user_id = auth.uid());
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'exercise_notes' and policyname = 'exercise_notes_update_owner'
  ) then
    create policy exercise_notes_update_owner on public.exercise_notes
      for update using (user_id = auth.uid()) with check (user_id = auth.uid());
  end if;

  if not exists (
    select 1 from pg_policies
    where schemaname = 'public' and tablename = 'exercise_notes' and policyname = 'exercise_notes_delete_owner'
  ) then
    create policy exercise_notes_delete_owner on public.exercise_notes
      for delete using (user_id = auth.uid());
  end if;
end$$;

grant select, insert, update, delete on public.exercise_notes to authenticated;

notify pgrst, 'reload schema';
