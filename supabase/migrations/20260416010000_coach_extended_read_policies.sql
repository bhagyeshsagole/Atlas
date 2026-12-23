-- ═══════════════════════════════════════════════════════════════
-- Migration 004: Coach Extended Read Policies
-- Allows coaches to read athlete workout details and progress goals.
-- Run in Supabase Dashboard → SQL Editor
-- ═══════════════════════════════════════════════════════════════

-- ── workout_sets (exercise-level set detail under each workout) ─────────────
DROP POLICY IF EXISTS "coach reads athlete workout_sets" ON public.workout_sets;
CREATE POLICY "coach reads athlete workout_sets" ON public.workout_sets
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.workouts w
      JOIN public.coach_athlete_relationships car
        ON car.athlete_id = w.user_id
      WHERE w.id = workout_sets.workout_id
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ── run_details (distance/pace/hr for run workouts) ─────────────────────────
DROP POLICY IF EXISTS "coach reads athlete run_details" ON public.run_details;
CREATE POLICY "coach reads athlete run_details" ON public.run_details
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.workouts w
      JOIN public.coach_athlete_relationships car
        ON car.athlete_id = w.user_id
      WHERE w.id = run_details.workout_id
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ── pr_goals (strength progression goals) ───────────────────────────────────
DROP POLICY IF EXISTS "coach reads athlete pr_goals" ON public.pr_goals;
CREATE POLICY "coach reads athlete pr_goals" ON public.pr_goals
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.coach_athlete_relationships car
      WHERE car.athlete_id = pr_goals.user_id
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ── run_goals (optional table in older environments) ────────────────────────
DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'public'
      AND table_name = 'run_goals'
  ) THEN
    EXECUTE 'DROP POLICY IF EXISTS "coach reads athlete run_goals" ON public.run_goals';
    EXECUTE '
      CREATE POLICY "coach reads athlete run_goals" ON public.run_goals
        FOR SELECT USING (
          EXISTS (
            SELECT 1
            FROM public.coach_athlete_relationships car
            WHERE car.athlete_id = run_goals.user_id
              AND car.coach_id = auth.uid()
              AND car.status = ''active''
          )
        )';
  END IF;
END
$$;

-- ── exercises (coach can read athlete custom exercises) ─────────────────────
DROP POLICY IF EXISTS "coach reads athlete custom exercises" ON public.exercises;
CREATE POLICY "coach reads athlete custom exercises" ON public.exercises
  FOR SELECT USING (
    created_by IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.coach_athlete_relationships car
      WHERE car.athlete_id = exercises.created_by
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ═══════════════════════════════════════════════════════════════
-- Done.
-- ═══════════════════════════════════════════════════════════════
