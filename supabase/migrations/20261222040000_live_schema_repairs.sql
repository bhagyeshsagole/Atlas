-- Differences between this folder and the live schema that was saved on 2026-12-23. Safe to run twice.

-- 1. The table for exercise notes never reached the server, so the logger could not keep a note.
create table if not exists public.exercise_notes (
    exercise_id uuid not null references public.exercises(id) on delete cascade,
    user_id uuid not null,
    note_text text not null default '',
    updated_at timestamptz not null default now(),
    primary key (exercise_id, user_id)
);
alter table public.exercise_notes enable row level security;
revoke all on public.exercise_notes from anon;
grant select, insert, update, delete on public.exercise_notes to authenticated;
do $$ begin
    if not exists (select from pg_policies where schemaname = 'public' and tablename = 'exercise_notes') then
        create policy "exercise_notes_manage_own" on public.exercise_notes for all to authenticated
            using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
    end if;
end $$;

-- 2. Three functions from an earlier version still run with full rights. One gives an email address for any user ID,
--    also without an account. The app and the coach website don't call them, so nobody may run them from outside.
do $$
declare old regprocedure;
begin
    foreach old in array array[
        to_regprocedure('public.profiles_public_lookup(uuid[])'),
        to_regprocedure('public.send_friend_request(text)'),
        to_regprocedure('public.remove_friend(uuid)')]
    loop
        if old is not null then execute format('revoke execute on function %s from public, anon, authenticated', old); end if;
    end loop;
end $$;

notify pgrst, 'reload schema';
