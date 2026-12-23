-- Add daily_calorie_floor to nutrition_goals for configurable lower bound
ALTER TABLE nutrition_goals ADD COLUMN IF NOT EXISTS daily_calorie_floor INT DEFAULT 1600;
