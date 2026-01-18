-- Add soft-delete columns to workout history tables (additive, safe with IF NOT EXISTS)
-- This allows marking rows as deleted without removing them, enabling sync of deletions.

-- workout_sessions
alter table if exists public.workout_sessions
add column if not exists deleted_at timestamptz null;

-- session_exercises
alter table if exists public.session_exercises
add column if not exists deleted_at timestamptz null;

-- set_logs
alter table if exists public.set_logs
add column if not exists deleted_at timestamptz null;

-- Note: routines table already has deleted_at from earlier migration.

-- Update updated_at when deleted_at changes (optional, but we rely on updated_at for sync)
-- We'll rely on the existing updated_at trigger, which fires on any update.
-- However, we need to ensure that setting deleted_at is considered an update.
-- The existing trigger `trg_workout_sessions_updated_at` already fires on UPDATE.
-- So we don't need an extra trigger.

-- Optional: add a partial index for faster queries of non-deleted rows?
-- We'll skip for now to keep migration minimal.

-- Notify PostgREST to reload schema (optional, comment for manual execution)
-- select pg_notify('pgrst', 'reload schema');
