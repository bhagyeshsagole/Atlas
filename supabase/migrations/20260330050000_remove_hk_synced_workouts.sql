-- Remove all HealthKit-synced workouts from Supabase.
-- HealthKit data now read directly on-device; Supabase stores only Atlas-logged workouts.

-- Cascade deletes to workout_sets and run_details via FK constraints,
-- or delete dependents explicitly first for safety.

DELETE FROM run_details
WHERE workout_id IN (
    SELECT id FROM workouts WHERE apple_health_id IS NOT NULL
);

DELETE FROM workout_sets
WHERE workout_id IN (
    SELECT id FROM workouts WHERE apple_health_id IS NOT NULL
);

DELETE FROM workouts
WHERE apple_health_id IS NOT NULL;
