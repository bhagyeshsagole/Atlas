begin;

-- Ensure set_updated_at helper exists
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
    new.updated_at = now();
    return new;
end;
$$;

-- Add created_at / updated_at columns to graph tables
alter table if exists public.session_exercises
    add column if not exists created_at timestamptz not null default now();
alter table if exists public.session_exercises
    add column if not exists updated_at timestamptz not null default now();

alter table if exists public.session_sets
    add column if not exists created_at timestamptz not null default now();
alter table if exists public.session_sets
    add column if not exists updated_at timestamptz not null default now();

alter table if exists public.session_set_tags
    add column if not exists created_at timestamptz not null default now();
alter table if exists public.session_set_tags
    add column if not exists updated_at timestamptz not null default now();

-- Backfill missing timestamps
update public.session_exercises set updated_at = coalesce(updated_at, created_at) where updated_at is null;
update public.session_sets set updated_at = coalesce(updated_at, created_at) where updated_at is null;
update public.session_set_tags set updated_at = coalesce(updated_at, created_at) where updated_at is null;

-- Updated_at triggers
drop trigger if exists trg_session_exercises_updated_at on public.session_exercises;
create trigger trg_session_exercises_updated_at
before update on public.session_exercises
for each row execute function public.set_updated_at();

drop trigger if exists trg_session_sets_updated_at on public.session_sets;
create trigger trg_session_sets_updated_at
before update on public.session_sets
for each row execute function public.set_updated_at();

drop trigger if exists trg_session_set_tags_updated_at on public.session_set_tags;
create trigger trg_session_set_tags_updated_at
before update on public.session_set_tags
for each row execute function public.set_updated_at();

-- Sync-friendly indexes
create index if not exists idx_session_exercises_user_updated_at on public.session_exercises (user_id, updated_at desc);
create index if not exists idx_session_sets_user_updated_at on public.session_sets (user_id, updated_at desc);
create index if not exists idx_session_set_tags_user_updated_at on public.session_set_tags (user_id, updated_at desc);

-- Helpful local_id indexes for conflict detection (non-unique for safety)
create index if not exists idx_session_exercises_user_local_id on public.session_exercises (user_id, local_id);
create index if not exists idx_session_sets_user_local_id on public.session_sets (user_id, local_id);

-- Replace delete_workout_session_graph to honor RLS and FK order
DROP FUNCTION IF EXISTS public.delete_workout_session_graph(uuid);
CREATE OR REPLACE FUNCTION public.delete_workout_session_graph(p_session_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    sess_user uuid;
    deleted_tags int := 0;
    deleted_session_sets int := 0;
    deleted_set_logs int := 0;
    deleted_exercises int := 0;
    deleted_sessions int := 0;
BEGIN
    SELECT user_id INTO sess_user FROM public.workout_sessions WHERE id = p_session_id;
    IF sess_user IS NULL THEN
        RAISE EXCEPTION 'Session not found: %', p_session_id;
    END IF;
    IF sess_user <> auth.uid() THEN
        RAISE EXCEPTION 'Not authorized to delete session %', p_session_id;
    END IF;

    -- Delete session_set_tags via session_sets
    DELETE FROM public.session_set_tags st
    USING public.session_sets ss
    WHERE st.set_id = ss.id AND ss.session_id = p_session_id;
    GET DIAGNOSTICS deleted_tags = ROW_COUNT;

    -- Delete session_sets
    DELETE FROM public.session_sets
    WHERE session_id = p_session_id;
    GET DIAGNOSTICS deleted_session_sets = ROW_COUNT;

    -- Delete set_logs linked through session_exercises
    DELETE FROM public.set_logs sl
    USING public.session_exercises se
    WHERE sl.session_exercise_id = se.id AND se.session_id = p_session_id;
    GET DIAGNOSTICS deleted_set_logs = ROW_COUNT;

    -- Delete session_exercises
    DELETE FROM public.session_exercises
    WHERE session_id = p_session_id;
    GET DIAGNOSTICS deleted_exercises = ROW_COUNT;

    -- Delete workout_sessions
    DELETE FROM public.workout_sessions
    WHERE id = p_session_id;
    GET DIAGNOSTICS deleted_sessions = ROW_COUNT;

    RETURN jsonb_build_object(
        'session_id', p_session_id,
        'deleted_tags', deleted_tags,
        'deleted_session_sets', deleted_session_sets,
        'deleted_set_logs', deleted_set_logs,
        'deleted_exercises', deleted_exercises,
        'deleted_sessions', deleted_sessions
    );
END;
$$;

GRANT EXECUTE ON FUNCTION public.delete_workout_session_graph(uuid) TO authenticated;

notify pgrst, 'reload schema';

commit;
