-- ============================================================
-- Atlas Nutrition Schema
-- ============================================================

-- nutrition_goals: one active row per user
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

CREATE POLICY "Users manage own nutrition goals"
    ON nutrition_goals FOR ALL
    USING  (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

CREATE TRIGGER trg_nutrition_goals_updated_at
    BEFORE UPDATE ON nutrition_goals
    FOR EACH ROW EXECUTE FUNCTION update_updated_at_column();

-- food_logs: individual meal entries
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

CREATE POLICY "Users manage own food logs"
    ON food_logs FOR ALL
    USING  (user_id = auth.uid())
    WITH CHECK (user_id = auth.uid());

CREATE INDEX idx_food_logs_user_logged_at ON food_logs (user_id, logged_at);
