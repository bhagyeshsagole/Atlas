-- Ensure workouts table allows authenticated users to insert their own rows.

ALTER TABLE IF EXISTS public.workouts ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename = 'workouts'
          AND policyname = 'Users can insert own workouts'
    ) THEN
        CREATE POLICY "Users can insert own workouts"
            ON public.workouts
            FOR INSERT
            WITH CHECK (auth.uid() = user_id);
    END IF;
END
$$;
