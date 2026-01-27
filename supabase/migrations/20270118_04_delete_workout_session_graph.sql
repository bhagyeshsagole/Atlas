begin;

drop function if exists public.delete_workout_session_graph(uuid);

create or replace function public.delete_workout_session_graph(session_uuid uuid)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
    sess_user uuid;
    deleted_set_tags_1 int := 0;
    deleted_set_tags_2 int := 0;
    deleted_session_sets int := 0;
    deleted_set_logs int := 0;
    deleted_exercises int := 0;
    deleted_sessions int := 0;
begin
    -- Validate session exists and belongs to caller
    select user_id into sess_user from public.workout_sessions where id = session_uuid;
    if sess_user is null then
        raise exception 'Session not found: %', session_uuid;
    end if;
    if sess_user <> auth.uid() then
        raise exception 'Not authorized to delete session: %', session_uuid;
    end if;

    -- 1. Delete session_set_tags linked via session_sets
    delete from public.session_set_tags
    using public.session_sets s
    where session_set_tags.set_id = s.id
      and s.session_id = session_uuid;
    get diagnostics deleted_set_tags_1 = row_count;

    -- 2. Delete session_set_tags linked via set_logs -> session_exercises
    delete from public.session_set_tags
    using public.set_logs l, public.session_exercises e
    where session_set_tags.set_id = l.id
      and l.session_exercise_id = e.id
      and e.session_id = session_uuid;
    get diagnostics deleted_set_tags_2 = row_count;

    -- 3. Delete session_sets
    delete from public.session_sets
    where session_id = session_uuid;
    get diagnostics deleted_session_sets = row_count;

    -- 4. Delete set_logs via session_exercises
    delete from public.set_logs
    using public.session_exercises e
    where set_logs.session_exercise_id = e.id
      and e.session_id = session_uuid;
    get diagnostics deleted_set_logs = row_count;

    -- 5. Delete session_exercises
    delete from public.session_exercises
    where session_id = session_uuid;
    get diagnostics deleted_exercises = row_count;

    -- 6. Delete workout_sessions
    delete from public.workout_sessions
    where id = session_uuid;
    get diagnostics deleted_sessions = row_count;

    -- Return counts for debugging
    return jsonb_build_object(
        'session_uuid', session_uuid,
        'deleted_set_tags', deleted_set_tags_1 + deleted_set_tags_2,
        'deleted_session_sets', deleted_session_sets,
        'deleted_set_logs', deleted_set_logs,
        'deleted_exercises', deleted_exercises,
        'deleted_sessions', deleted_sessions
    );
end;
$$;

grant execute on function public.delete_workout_session_graph(uuid) to authenticated;

notify pgrst, 'reload schema';

commit;
