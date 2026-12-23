-- Workout scorecards: one row per workout, stores computed scores.

CREATE TABLE IF NOT EXISTS public.workout_scorecards (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    workout_id      UUID NOT NULL REFERENCES public.workouts(id) ON DELETE CASCADE,
    overall_score   FLOAT NOT NULL,
    muscle_scores   JSONB NOT NULL DEFAULT '[]',
    next_targets    JSONB NOT NULL DEFAULT '[]',
    created_at      TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(workout_id)
);

ALTER TABLE public.workout_scorecards ENABLE ROW LEVEL SECURITY;

DO $$ BEGIN
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE tablename = 'workout_scorecards'
          AND policyname = 'Users can manage own scorecards'
    ) THEN
        CREATE POLICY "Users can manage own scorecards"
            ON public.workout_scorecards
            FOR ALL
            USING (LOWER(user_id::text) = LOWER(auth.uid()::text));
    END IF;
END $$;

-- Nutrition score columns on health_metrics (computed per-day, cached)
ALTER TABLE public.health_metrics
    ADD COLUMN IF NOT EXISTS nutrition_score       FLOAT,
    ADD COLUMN IF NOT EXISTS nutrition_score_details JSONB;
