-- Allow sets to specify that entered weight is per hand (e.g., dumbbells).
-- Stored weight remains the entered per-hand value; analytics can count total load via this flag.

alter table public.workout_sets
    add column if not exists is_each_hand boolean not null default false;
