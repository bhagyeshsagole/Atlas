-- ═══════════════════════════════════════════════════════════════
-- Migration 005: Coach Legacy + Scorecard Read Policies
-- Optional compatibility policies for environments with legacy
-- workout detail storage or workout scorecards.
-- ═══════════════════════════════════════════════════════════════

-- ── workout_exercises (legacy detail table, if present) ─────────────────────
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name = 'workout_exercises'
  ) AND EXISTS (
    SELECT 1
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'workout_exercises'
      AND column_name = 'workout_log_id'
  ) THEN
    EXECUTE 'DROP POLICY IF EXISTS "coach reads athlete workout_exercises" ON public.workout_exercises';
    EXECUTE '
      CREATE POLICY "coach reads athlete workout_exercises" ON public.workout_exercises
        FOR SELECT USING (
          EXISTS (
            SELECT 1
            FROM public.workouts w
            JOIN public.coach_athlete_relationships car
              ON car.athlete_id = w.user_id
            WHERE w.id = workout_exercises.workout_log_id
              AND car.coach_id = auth.uid()
              AND car.status = ''active''
          )
        )';
  END IF;
END
$$;

-- ── workout_scorecards (muscle score + next target metadata) ────────────────
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name = 'workout_scorecards'
  ) THEN
    EXECUTE 'DROP POLICY IF EXISTS "coach reads athlete workout_scorecards" ON public.workout_scorecards';
    EXECUTE '
      CREATE POLICY "coach reads athlete workout_scorecards" ON public.workout_scorecards
        FOR SELECT USING (
          EXISTS (
            SELECT 1
            FROM public.coach_athlete_relationships car
            WHERE car.athlete_id = workout_scorecards.user_id
              AND car.coach_id = auth.uid()
              AND car.status = ''active''
          )
        )';
  END IF;
END
$$;

-- ═══════════════════════════════════════════════════════════════
-- Done.
-- ═══════════════════════════════════════════════════════════════
