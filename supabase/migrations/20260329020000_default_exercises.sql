-- ============================================================
-- Default Exercise Library
-- Migration: 20260329_002_default_exercises
-- ============================================================
-- All rows have is_default = true, created_by = null.
-- Readable by every authenticated user via RLS policy.
-- ============================================================

insert into public.exercises (name, muscle_group, category, is_default, created_by) values

-- ── CHEST ──────────────────────────────────────────────────
('Bench Press',              'chest', 'compound',   true, null),
('Incline Bench Press',      'chest', 'compound',   true, null),
('Decline Bench Press',      'chest', 'compound',   true, null),
('Dumbbell Bench Press',     'chest', 'compound',   true, null),
('Incline Dumbbell Press',   'chest', 'compound',   true, null),
('Cable Fly',                'chest', 'cable',      true, null),
('Dumbbell Fly',             'chest', 'isolation',  true, null),
('Chest Dip',                'chest', 'bodyweight', true, null),
('Push-Up',                  'chest', 'bodyweight', true, null),
('Machine Chest Press',      'chest', 'machine',    true, null),
('Pec Deck',                 'chest', 'machine',    true, null),

-- ── BACK ───────────────────────────────────────────────────
('Deadlift',                 'back', 'compound',    true, null),
('Pull-Up',                  'back', 'bodyweight',  true, null),
('Chin-Up',                  'back', 'bodyweight',  true, null),
('Barbell Row',              'back', 'compound',    true, null),
('Dumbbell Row',             'back', 'compound',    true, null),
('Seated Cable Row',         'back', 'cable',       true, null),
('Lat Pulldown',             'back', 'cable',       true, null),
('T-Bar Row',                'back', 'compound',    true, null),
('Face Pull',                'back', 'cable',       true, null),
('Machine Row',              'back', 'machine',     true, null),
('Straight-Arm Pulldown',    'back', 'cable',       true, null),

-- ── SHOULDERS ──────────────────────────────────────────────
('Overhead Press',           'shoulders', 'compound',   true, null),
('Dumbbell Shoulder Press',  'shoulders', 'compound',   true, null),
('Lateral Raise',            'shoulders', 'isolation',  true, null),
('Cable Lateral Raise',      'shoulders', 'cable',      true, null),
('Front Raise',              'shoulders', 'isolation',  true, null),
('Rear Delt Fly',            'shoulders', 'isolation',  true, null),
('Arnold Press',             'shoulders', 'compound',   true, null),
('Upright Row',              'shoulders', 'compound',   true, null),
('Machine Shoulder Press',   'shoulders', 'machine',    true, null),

-- ── BICEPS ─────────────────────────────────────────────────
('Barbell Curl',             'biceps', 'isolation',  true, null),
('Dumbbell Curl',            'biceps', 'isolation',  true, null),
('Hammer Curl',              'biceps', 'isolation',  true, null),
('Incline Dumbbell Curl',    'biceps', 'isolation',  true, null),
('Cable Curl',               'biceps', 'cable',      true, null),
('Preacher Curl',            'biceps', 'isolation',  true, null),
('Concentration Curl',       'biceps', 'isolation',  true, null),
('Machine Curl',             'biceps', 'machine',    true, null),

-- ── TRICEPS ────────────────────────────────────────────────
('Tricep Pushdown',          'triceps', 'cable',      true, null),
('Overhead Tricep Extension','triceps', 'cable',      true, null),
('Skull Crusher',            'triceps', 'isolation',  true, null),
('Close-Grip Bench Press',   'triceps', 'compound',   true, null),
('Tricep Dip',               'triceps', 'bodyweight', true, null),
('Diamond Push-Up',          'triceps', 'bodyweight', true, null),
('Cable Kickback',           'triceps', 'cable',      true, null),
('Machine Tricep Extension', 'triceps', 'machine',    true, null),

-- ── QUADS ──────────────────────────────────────────────────
('Squat',                    'quads', 'compound',    true, null),
('Front Squat',              'quads', 'compound',    true, null),
('Hack Squat',               'quads', 'machine',     true, null),
('Leg Press',                'quads', 'machine',     true, null),
('Leg Extension',            'quads', 'machine',     true, null),
('Bulgarian Split Squat',    'quads', 'compound',    true, null),
('Lunge',                    'quads', 'compound',    true, null),
('Walking Lunge',            'quads', 'compound',    true, null),
('Goblet Squat',             'quads', 'compound',    true, null),

-- ── HAMSTRINGS ─────────────────────────────────────────────
('Romanian Deadlift',        'hamstrings', 'compound',   true, null),
('Leg Curl',                 'hamstrings', 'machine',    true, null),
('Nordic Hamstring Curl',    'hamstrings', 'bodyweight', true, null),
('Stiff-Leg Deadlift',       'hamstrings', 'compound',   true, null),
('Glute Ham Raise',          'hamstrings', 'bodyweight', true, null),
('Cable Pull-Through',       'hamstrings', 'cable',      true, null),

-- ── GLUTES ─────────────────────────────────────────────────
('Hip Thrust',               'glutes', 'compound',    true, null),
('Glute Bridge',             'glutes', 'bodyweight',  true, null),
('Cable Kickback',           'glutes', 'cable',       true, null),
('Sumo Deadlift',            'glutes', 'compound',    true, null),
('Step-Up',                  'glutes', 'compound',    true, null),
('Abductor Machine',         'glutes', 'machine',     true, null),

-- ── CALVES ─────────────────────────────────────────────────
('Standing Calf Raise',      'calves', 'isolation',  true, null),
('Seated Calf Raise',        'calves', 'machine',    true, null),
('Leg Press Calf Raise',     'calves', 'machine',    true, null),
('Single-Leg Calf Raise',    'calves', 'bodyweight', true, null),

-- ── CORE ───────────────────────────────────────────────────
('Plank',                    'core', 'bodyweight', true, null),
('Cable Crunch',             'core', 'cable',      true, null),
('Hanging Leg Raise',        'core', 'bodyweight', true, null),
('Ab Wheel Rollout',         'core', 'bodyweight', true, null),
('Russian Twist',            'core', 'bodyweight', true, null),
('Crunch',                   'core', 'bodyweight', true, null),
('Dead Bug',                 'core', 'bodyweight', true, null),
('Pallof Press',             'core', 'cable',      true, null),
('V-Up',                     'core', 'bodyweight', true, null),

-- ── FULL BODY ──────────────────────────────────────────────
('Power Clean',              'full_body', 'compound',   true, null),
('Hang Clean',               'full_body', 'compound',   true, null),
('Thruster',                 'full_body', 'compound',   true, null),
('Burpee',                   'full_body', 'bodyweight', true, null),
('Kettlebell Swing',         'full_body', 'compound',   true, null),
('Clean and Press',          'full_body', 'compound',   true, null),
('Farmer Carry',             'full_body', 'compound',   true, null),
('Battle Ropes',             'full_body', 'compound',   true, null);
