-- Normalize UUID text casing and harden RLS comparisons to be case-insensitive.
-- This is a safety migration for clients that may have sent mixed-case UUID strings.

-- ---------------------------------------------------------------------------
-- 1) Normalize stored UUID text representation (no-op for already canonical UUIDs)
-- ---------------------------------------------------------------------------

UPDATE public.users
SET id = LOWER(id::text)::uuid
WHERE id::text <> LOWER(id::text);

UPDATE public.workouts
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.workout_templates
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.food_logs
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.nutrition_goals
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.health_metrics
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.ai_insights
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.pr_goals
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.training_blueprints
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

UPDATE public.saved_videos
SET user_id = LOWER(user_id::text)::uuid
WHERE user_id::text <> LOWER(user_id::text);

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'exercise_notes') THEN
    UPDATE public.exercise_notes
    SET user_id = LOWER(user_id::text)::uuid
    WHERE user_id::text <> LOWER(user_id::text);
  END IF;
END $$;

UPDATE public.exercises
SET created_by = LOWER(created_by::text)::uuid
WHERE created_by IS NOT NULL
  AND created_by::text <> LOWER(created_by::text);

-- ---------------------------------------------------------------------------
-- 2) Recreate RLS policies using case-insensitive UUID text comparison
-- ---------------------------------------------------------------------------

-- users
DROP POLICY IF EXISTS "users: select own" ON public.users;
DROP POLICY IF EXISTS "users: insert own" ON public.users;
DROP POLICY IF EXISTS "users: update own" ON public.users;
DROP POLICY IF EXISTS "users: delete own" ON public.users;

CREATE POLICY "users: select own" ON public.users
FOR SELECT USING (LOWER(id::text) = LOWER(auth.uid()::text));

CREATE POLICY "users: insert own" ON public.users
FOR INSERT WITH CHECK (LOWER(id::text) = LOWER(auth.uid()::text));

CREATE POLICY "users: update own" ON public.users
FOR UPDATE USING (LOWER(id::text) = LOWER(auth.uid()::text));

CREATE POLICY "users: delete own" ON public.users
FOR DELETE USING (LOWER(id::text) = LOWER(auth.uid()::text));

-- training_blueprints
DROP POLICY IF EXISTS "blueprints: select own" ON public.training_blueprints;
DROP POLICY IF EXISTS "blueprints: insert own" ON public.training_blueprints;
DROP POLICY IF EXISTS "blueprints: update own" ON public.training_blueprints;
DROP POLICY IF EXISTS "blueprints: delete own" ON public.training_blueprints;

CREATE POLICY "blueprints: select own" ON public.training_blueprints
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "blueprints: insert own" ON public.training_blueprints
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "blueprints: update own" ON public.training_blueprints
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "blueprints: delete own" ON public.training_blueprints
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- blueprint_days (via parent blueprint ownership)
DROP POLICY IF EXISTS "blueprint_days: select via blueprint" ON public.blueprint_days;
DROP POLICY IF EXISTS "blueprint_days: insert via blueprint" ON public.blueprint_days;
DROP POLICY IF EXISTS "blueprint_days: update via blueprint" ON public.blueprint_days;
DROP POLICY IF EXISTS "blueprint_days: delete via blueprint" ON public.blueprint_days;

CREATE POLICY "blueprint_days: select via blueprint" ON public.blueprint_days
FOR SELECT USING (
    EXISTS (
        SELECT 1
        FROM public.training_blueprints b
        WHERE b.id = blueprint_id
          AND LOWER(b.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "blueprint_days: insert via blueprint" ON public.blueprint_days
FOR INSERT WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.training_blueprints b
        WHERE b.id = blueprint_id
          AND LOWER(b.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "blueprint_days: update via blueprint" ON public.blueprint_days
FOR UPDATE USING (
    EXISTS (
        SELECT 1
        FROM public.training_blueprints b
        WHERE b.id = blueprint_id
          AND LOWER(b.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "blueprint_days: delete via blueprint" ON public.blueprint_days
FOR DELETE USING (
    EXISTS (
        SELECT 1
        FROM public.training_blueprints b
        WHERE b.id = blueprint_id
          AND LOWER(b.user_id::text) = LOWER(auth.uid()::text)
    )
);

-- workouts
DROP POLICY IF EXISTS "workouts: select own" ON public.workouts;
DROP POLICY IF EXISTS "workouts: insert own" ON public.workouts;
DROP POLICY IF EXISTS "workouts: update own" ON public.workouts;
DROP POLICY IF EXISTS "workouts: delete own" ON public.workouts;

CREATE POLICY "workouts: select own" ON public.workouts
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "workouts: insert own" ON public.workouts
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "workouts: update own" ON public.workouts
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "workouts: delete own" ON public.workouts
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- exercises
DROP POLICY IF EXISTS "exercises: select defaults" ON public.exercises;
DROP POLICY IF EXISTS "exercises: select own custom" ON public.exercises;
DROP POLICY IF EXISTS "exercises: insert own" ON public.exercises;
DROP POLICY IF EXISTS "exercises: update own" ON public.exercises;
DROP POLICY IF EXISTS "exercises: delete own" ON public.exercises;

CREATE POLICY "exercises: select defaults" ON public.exercises
FOR SELECT USING (is_default = true);

CREATE POLICY "exercises: select own custom" ON public.exercises
FOR SELECT USING (LOWER(created_by::text) = LOWER(auth.uid()::text));

CREATE POLICY "exercises: insert own" ON public.exercises
FOR INSERT WITH CHECK (
    is_default = false
    AND LOWER(created_by::text) = LOWER(auth.uid()::text)
);

CREATE POLICY "exercises: update own" ON public.exercises
FOR UPDATE USING (
    is_default = false
    AND LOWER(created_by::text) = LOWER(auth.uid()::text)
);

CREATE POLICY "exercises: delete own" ON public.exercises
FOR DELETE USING (
    is_default = false
    AND LOWER(created_by::text) = LOWER(auth.uid()::text)
);

-- workout_sets (via parent workout ownership)
DROP POLICY IF EXISTS "workout_sets: select via workout" ON public.workout_sets;
DROP POLICY IF EXISTS "workout_sets: insert via workout" ON public.workout_sets;
DROP POLICY IF EXISTS "workout_sets: update via workout" ON public.workout_sets;
DROP POLICY IF EXISTS "workout_sets: delete via workout" ON public.workout_sets;

CREATE POLICY "workout_sets: select via workout" ON public.workout_sets
FOR SELECT USING (
    EXISTS (
        SELECT 1
        FROM public.workouts w
        WHERE w.id = workout_id
          AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "workout_sets: insert via workout" ON public.workout_sets
FOR INSERT WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.workouts w
        WHERE w.id = workout_id
          AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "workout_sets: update via workout" ON public.workout_sets
FOR UPDATE USING (
    EXISTS (
        SELECT 1
        FROM public.workouts w
        WHERE w.id = workout_id
          AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "workout_sets: delete via workout" ON public.workout_sets
FOR DELETE USING (
    EXISTS (
        SELECT 1
        FROM public.workouts w
        WHERE w.id = workout_id
          AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)
    )
);

-- run_details (only if table exists, created by later migration)
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'run_details') THEN
    DROP POLICY IF EXISTS "run_details: select via workout" ON public.run_details;
    DROP POLICY IF EXISTS "run_details: insert via workout" ON public.run_details;
    DROP POLICY IF EXISTS "run_details: update via workout" ON public.run_details;
    DROP POLICY IF EXISTS "run_details: delete via workout" ON public.run_details;
    EXECUTE $p$
      CREATE POLICY "run_details: select via workout" ON public.run_details
      FOR SELECT USING (EXISTS (SELECT 1 FROM public.workouts w WHERE w.id = workout_id AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)))
    $p$;
    EXECUTE $p$
      CREATE POLICY "run_details: insert via workout" ON public.run_details
      FOR INSERT WITH CHECK (EXISTS (SELECT 1 FROM public.workouts w WHERE w.id = workout_id AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)))
    $p$;
    EXECUTE $p$
      CREATE POLICY "run_details: update via workout" ON public.run_details
      FOR UPDATE USING (EXISTS (SELECT 1 FROM public.workouts w WHERE w.id = workout_id AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)))
    $p$;
    EXECUTE $p$
      CREATE POLICY "run_details: delete via workout" ON public.run_details
      FOR DELETE USING (EXISTS (SELECT 1 FROM public.workouts w WHERE w.id = workout_id AND LOWER(w.user_id::text) = LOWER(auth.uid()::text)))
    $p$;
  END IF;
END $$;

-- pr_goals
DROP POLICY IF EXISTS "pr_goals: select own" ON public.pr_goals;
DROP POLICY IF EXISTS "pr_goals: insert own" ON public.pr_goals;
DROP POLICY IF EXISTS "pr_goals: update own" ON public.pr_goals;
DROP POLICY IF EXISTS "pr_goals: delete own" ON public.pr_goals;

CREATE POLICY "pr_goals: select own" ON public.pr_goals
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "pr_goals: insert own" ON public.pr_goals
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "pr_goals: update own" ON public.pr_goals
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "pr_goals: delete own" ON public.pr_goals
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- health_metrics
DROP POLICY IF EXISTS "health_metrics: select own" ON public.health_metrics;
DROP POLICY IF EXISTS "health_metrics: insert own" ON public.health_metrics;
DROP POLICY IF EXISTS "health_metrics: update own" ON public.health_metrics;
DROP POLICY IF EXISTS "health_metrics: delete own" ON public.health_metrics;

CREATE POLICY "health_metrics: select own" ON public.health_metrics
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "health_metrics: insert own" ON public.health_metrics
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "health_metrics: update own" ON public.health_metrics
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "health_metrics: delete own" ON public.health_metrics
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- ai_insights
DROP POLICY IF EXISTS "ai_insights: select own" ON public.ai_insights;
DROP POLICY IF EXISTS "ai_insights: insert own" ON public.ai_insights;
DROP POLICY IF EXISTS "ai_insights: delete own" ON public.ai_insights;

CREATE POLICY "ai_insights: select own" ON public.ai_insights
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "ai_insights: insert own" ON public.ai_insights
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "ai_insights: delete own" ON public.ai_insights
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- workout_templates
DROP POLICY IF EXISTS "workout_templates: select own" ON public.workout_templates;
DROP POLICY IF EXISTS "workout_templates: insert own" ON public.workout_templates;
DROP POLICY IF EXISTS "workout_templates: update own" ON public.workout_templates;
DROP POLICY IF EXISTS "workout_templates: delete own" ON public.workout_templates;

CREATE POLICY "workout_templates: select own" ON public.workout_templates
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "workout_templates: insert own" ON public.workout_templates
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "workout_templates: update own" ON public.workout_templates
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "workout_templates: delete own" ON public.workout_templates
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- template_exercises (via parent template ownership)
DROP POLICY IF EXISTS "template_exercises: select via template" ON public.template_exercises;
DROP POLICY IF EXISTS "template_exercises: insert via template" ON public.template_exercises;
DROP POLICY IF EXISTS "template_exercises: update via template" ON public.template_exercises;
DROP POLICY IF EXISTS "template_exercises: delete via template" ON public.template_exercises;

CREATE POLICY "template_exercises: select via template" ON public.template_exercises
FOR SELECT USING (
    EXISTS (
        SELECT 1
        FROM public.workout_templates t
        WHERE t.id = template_id
          AND LOWER(t.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "template_exercises: insert via template" ON public.template_exercises
FOR INSERT WITH CHECK (
    EXISTS (
        SELECT 1
        FROM public.workout_templates t
        WHERE t.id = template_id
          AND LOWER(t.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "template_exercises: update via template" ON public.template_exercises
FOR UPDATE USING (
    EXISTS (
        SELECT 1
        FROM public.workout_templates t
        WHERE t.id = template_id
          AND LOWER(t.user_id::text) = LOWER(auth.uid()::text)
    )
);

CREATE POLICY "template_exercises: delete via template" ON public.template_exercises
FOR DELETE USING (
    EXISTS (
        SELECT 1
        FROM public.workout_templates t
        WHERE t.id = template_id
          AND LOWER(t.user_id::text) = LOWER(auth.uid()::text)
    )
);

-- nutrition_goals
DROP POLICY IF EXISTS "Users manage own nutrition goals" ON public.nutrition_goals;
DROP POLICY IF EXISTS "nutrition_goals_select" ON public.nutrition_goals;
DROP POLICY IF EXISTS "nutrition_goals_insert" ON public.nutrition_goals;
DROP POLICY IF EXISTS "nutrition_goals_update" ON public.nutrition_goals;
DROP POLICY IF EXISTS "nutrition_goals_delete" ON public.nutrition_goals;

CREATE POLICY "nutrition_goals_select" ON public.nutrition_goals
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "nutrition_goals_insert" ON public.nutrition_goals
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "nutrition_goals_update" ON public.nutrition_goals
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text))
WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "nutrition_goals_delete" ON public.nutrition_goals
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- food_logs
DROP POLICY IF EXISTS "Users manage own food logs" ON public.food_logs;
DROP POLICY IF EXISTS "food_logs_select" ON public.food_logs;
DROP POLICY IF EXISTS "food_logs_insert" ON public.food_logs;
DROP POLICY IF EXISTS "food_logs_update" ON public.food_logs;
DROP POLICY IF EXISTS "food_logs_delete" ON public.food_logs;

CREATE POLICY "food_logs_select" ON public.food_logs
FOR SELECT USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "food_logs_insert" ON public.food_logs
FOR INSERT WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "food_logs_update" ON public.food_logs
FOR UPDATE USING (LOWER(user_id::text) = LOWER(auth.uid()::text))
WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));

CREATE POLICY "food_logs_delete" ON public.food_logs
FOR DELETE USING (LOWER(user_id::text) = LOWER(auth.uid()::text));

-- exercise_notes (only if table exists)
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'public' AND tablename = 'exercise_notes') THEN
    DROP POLICY IF EXISTS "Users manage their own exercise notes" ON public.exercise_notes;
    DROP POLICY IF EXISTS "exercise_notes_manage_own" ON public.exercise_notes;
    EXECUTE $p$
      CREATE POLICY "exercise_notes_manage_own" ON public.exercise_notes
      FOR ALL USING (LOWER(user_id::text) = LOWER(auth.uid()::text))
      WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text))
    $p$;
  END IF;
END $$;

-- saved_videos
DROP POLICY IF EXISTS "Users can manage own videos" ON public.saved_videos;
DROP POLICY IF EXISTS "saved_videos_manage_own" ON public.saved_videos;

CREATE POLICY "saved_videos_manage_own" ON public.saved_videos
FOR ALL USING (LOWER(user_id::text) = LOWER(auth.uid()::text))
WITH CHECK (LOWER(user_id::text) = LOWER(auth.uid()::text));
