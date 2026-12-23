-- ═══════════════════════════════════════════════════════════════
-- Migration 20260416012000: Coach Base Read Policies
-- Ensures coaches can read active athletes' base health/workout/nutrition data.
-- ═══════════════════════════════════════════════════════════════

-- ── health_metrics ───────────────────────────────────────────────
DROP POLICY IF EXISTS "coach reads athlete health_metrics" ON public.health_metrics;
CREATE POLICY "coach reads athlete health_metrics" ON public.health_metrics
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.coach_athlete_relationships car
      WHERE car.athlete_id = health_metrics.user_id
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ── workouts ─────────────────────────────────────────────────────
DROP POLICY IF EXISTS "coach reads athlete workouts" ON public.workouts;
CREATE POLICY "coach reads athlete workouts" ON public.workouts
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.coach_athlete_relationships car
      WHERE car.athlete_id = workouts.user_id
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ── food_logs ────────────────────────────────────────────────────
DROP POLICY IF EXISTS "coach reads athlete food_logs" ON public.food_logs;
CREATE POLICY "coach reads athlete food_logs" ON public.food_logs
  FOR SELECT USING (
    EXISTS (
      SELECT 1
      FROM public.coach_athlete_relationships car
      WHERE car.athlete_id = food_logs.user_id
        AND car.coach_id = auth.uid()
        AND car.status = 'active'
    )
  );

-- ═══════════════════════════════════════════════════════════════
-- Done.
-- ═══════════════════════════════════════════════════════════════
