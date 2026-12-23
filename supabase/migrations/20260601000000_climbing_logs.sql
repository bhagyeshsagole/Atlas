-- Add location column to workouts table for bouldering gym/crag tracking
ALTER TABLE workouts ADD COLUMN IF NOT EXISTS location TEXT;

-- Create climbing_logs table for grade-based climb tracking
CREATE TABLE IF NOT EXISTS climbing_logs (
    id           UUID        PRIMARY KEY DEFAULT gen_random_uuid(),
    workout_id   UUID        NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
    user_id      UUID        NOT NULL REFERENCES users(id)    ON DELETE CASCADE,
    grade_system TEXT        NOT NULL,
    grade        TEXT        NOT NULL,
    attempts     INT         NOT NULL DEFAULT 1,
    result       TEXT        NOT NULL CHECK (result IN ('project', 'send', 'flash')),
    logged_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Enable RLS
ALTER TABLE climbing_logs ENABLE ROW LEVEL SECURITY;

-- Users can only access their own climbing logs
DROP POLICY IF EXISTS "Users own their climbing logs" ON climbing_logs;
CREATE POLICY "Users own their climbing logs"
    ON climbing_logs
    FOR ALL
    USING (auth.uid()::text = user_id::text);

-- Index for fast lookup by workout
CREATE INDEX IF NOT EXISTS climbing_logs_workout_id_idx ON climbing_logs (workout_id);
CREATE INDEX IF NOT EXISTS climbing_logs_user_id_idx    ON climbing_logs (user_id);
