-- Fix food_logs RLS: drop the combined FOR ALL policy and replace with
-- explicit per-operation policies so INSERT is unambiguously allowed.

DO $$
BEGIN
    -- Drop existing combined policy if it exists
    DROP POLICY IF EXISTS "Users manage own food logs" ON food_logs;

    -- SELECT
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'food_logs'
          AND policyname = 'food_logs_select'
    ) THEN
        CREATE POLICY "food_logs_select"
            ON food_logs FOR SELECT
            USING (user_id = auth.uid());
    END IF;

    -- INSERT
    IF NOT EXISTS (
        SELECT 1 FROM pg_policies
        WHERE schemaname = 'public' AND tablename = 'food_logs'
          AND policyname = 'food_logs_insert'
    ) THEN
        CREATE POLICY "food_logs_insert"
            ON food_logs FOR INSERT
            WITH CHECK (user_id = auth.uid());
    END IF;

    -- UPDATE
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

    -- DELETE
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
