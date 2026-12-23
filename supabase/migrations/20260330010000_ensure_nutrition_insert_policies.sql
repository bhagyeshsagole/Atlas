-- Ensure nutrition tables have authenticated insert policies.

ALTER TABLE IF EXISTS nutrition_goals ENABLE ROW LEVEL SECURITY;
ALTER TABLE IF EXISTS food_logs ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'nutrition_goals'
          AND policyname = 'Users manage own nutrition goals'
    ) THEN
        CREATE POLICY "Users manage own nutrition goals"
            ON nutrition_goals FOR ALL
            USING (user_id = auth.uid())
            WITH CHECK (user_id = auth.uid());
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'food_logs'
          AND policyname = 'Users manage own food logs'
    ) THEN
        CREATE POLICY "Users manage own food logs"
            ON food_logs FOR ALL
            USING (user_id = auth.uid())
            WITH CHECK (user_id = auth.uid());
    END IF;
END
$$;
