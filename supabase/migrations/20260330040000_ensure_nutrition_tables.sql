-- Ensure nutrition_goals and food_logs tables exist with correct RLS.
-- Safe to run against a fresh or partially-migrated Supabase instance.

-- ── nutrition_goals ───────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS nutrition_goals (
    id                      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id                 uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    daily_calorie_target    int  NOT NULL DEFAULT 2200,
    daily_protein_target_g  int  NOT NULL DEFAULT 160,
    daily_fiber_target_g    int  NULL,
    is_active               boolean NOT NULL DEFAULT true,
    created_at              timestamptz NOT NULL DEFAULT now(),
    updated_at              timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE nutrition_goals ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    DROP POLICY IF EXISTS "Users manage own nutrition goals" ON nutrition_goals;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'nutrition_goals'
          AND policyname = 'nutrition_goals_select'
    ) THEN
        CREATE POLICY "nutrition_goals_select"
            ON nutrition_goals FOR SELECT
            USING (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'nutrition_goals'
          AND policyname = 'nutrition_goals_insert'
    ) THEN
        CREATE POLICY "nutrition_goals_insert"
            ON nutrition_goals FOR INSERT
            WITH CHECK (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'nutrition_goals'
          AND policyname = 'nutrition_goals_update'
    ) THEN
        CREATE POLICY "nutrition_goals_update"
            ON nutrition_goals FOR UPDATE
            USING (user_id = auth.uid())
            WITH CHECK (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'nutrition_goals'
          AND policyname = 'nutrition_goals_delete'
    ) THEN
        CREATE POLICY "nutrition_goals_delete"
            ON nutrition_goals FOR DELETE
            USING (user_id = auth.uid());
    END IF;
END
$$;

-- ── food_logs ─────────────────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS food_logs (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id       uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    meal_type     text NOT NULL CHECK (meal_type IN (
                      'breakfast','lunch','dinner','snack',
                      'pre_workout','post_workout')),
    description   text NOT NULL,
    calories      int  NULL,
    protein_g     float NULL,
    carbs_g       float NULL,
    fat_g         float NULL,
    fiber_g       float NULL,
    logged_at     timestamptz NOT NULL DEFAULT now(),
    ai_analysis   text NULL,
    created_at    timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE food_logs ENABLE ROW LEVEL SECURITY;

CREATE INDEX IF NOT EXISTS idx_food_logs_user_logged_at ON food_logs (user_id, logged_at);

DO $$
BEGIN
    DROP POLICY IF EXISTS "Users manage own food logs" ON food_logs;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'food_logs'
          AND policyname = 'food_logs_select'
    ) THEN
        CREATE POLICY "food_logs_select"
            ON food_logs FOR SELECT
            USING (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'food_logs'
          AND policyname = 'food_logs_insert'
    ) THEN
        CREATE POLICY "food_logs_insert"
            ON food_logs FOR INSERT
            WITH CHECK (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'food_logs'
          AND policyname = 'food_logs_update'
    ) THEN
        CREATE POLICY "food_logs_update"
            ON food_logs FOR UPDATE
            USING (user_id = auth.uid())
            WITH CHECK (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'food_logs'
          AND policyname = 'food_logs_delete'
    ) THEN
        CREATE POLICY "food_logs_delete"
            ON food_logs FOR DELETE
            USING (user_id = auth.uid());
    END IF;
END
$$;
