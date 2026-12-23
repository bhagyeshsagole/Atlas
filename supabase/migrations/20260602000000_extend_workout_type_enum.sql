-- Extend workout_type CHECK constraints to include 'stretch' and 'climb'.
-- Both workouts and workout_templates had the old constraint ('lift','run','swim','other').

-- workouts table
ALTER TABLE public.workouts
    DROP CONSTRAINT IF EXISTS workouts_workout_type_check;

ALTER TABLE public.workouts
    ADD CONSTRAINT workouts_workout_type_check
    CHECK (workout_type IN ('lift','run','swim','other','stretch','climb'));

-- workout_templates table
ALTER TABLE public.workout_templates
    DROP CONSTRAINT IF EXISTS workout_templates_workout_type_check;

ALTER TABLE public.workout_templates
    ADD CONSTRAINT workout_templates_workout_type_check
    CHECK (workout_type IN ('lift','run','swim','other','stretch','climb'));
