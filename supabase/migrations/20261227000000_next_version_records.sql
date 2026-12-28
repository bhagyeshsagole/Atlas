-- New kinds of private records for the next version. Nothing is removed, and every statement can run twice.
alter table public.athlete_records drop constraint if exists athlete_records_kind_check;
alter table public.athlete_records add constraint athlete_records_kind_check check (kind in (
    'gym_profile', 'movement_setup', 'climb_project', 'hang_session', 'hand_check', 'athlete_mode', 'race',
    'race_budget', 'race_fuel', 'race_checklist', 'gear', 'shoe', 'swim_test', 'open_water_swim', 'brick',
    'meal_template', 'studio_project', 'progression_goal', 'crag_conditions', 'preferences',
    'night', 'food_target', 'exercise_link', 'after_session', 'goal', 'goal_day', 'tape'));
