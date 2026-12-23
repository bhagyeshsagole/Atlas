-- Atlas user-id diagnostics
SELECT id FROM users;
SELECT DISTINCT user_id FROM workouts;
SELECT DISTINCT user_id FROM workout_templates;
SELECT DISTINCT user_id FROM food_logs;
SELECT DISTINCT user_id FROM pr_goals;
SELECT DISTINCT user_id FROM run_goals;

-- Run context diagnostics (tags + notes)
SELECT id, user_id, workout_type, workout_subtype, notes, apple_health_id
FROM workouts
WHERE workout_type = 'run'
ORDER BY started_at DESC
LIMIT 100;

-- Run metrics diagnostics
SELECT workout_id, distance_km, avg_pace_sec_per_km
FROM run_details
ORDER BY workout_id DESC
LIMIT 100;
