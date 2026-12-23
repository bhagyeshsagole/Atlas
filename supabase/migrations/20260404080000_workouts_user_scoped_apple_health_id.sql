-- Fix duplicate-key collisions across different users/devices.
-- Old schema had a global unique constraint on workouts.apple_health_id.
-- This migration scopes uniqueness to each user and makes comparison case-insensitive.

-- Drop legacy global unique constraint if present.
alter table public.workouts
  drop constraint if exists workouts_apple_health_id_key;

-- Also drop legacy global unique index if it exists under an index name.
drop index if exists public.workouts_apple_health_id_key;

-- Normalize existing values to lowercase for deterministic comparisons.
update public.workouts
set apple_health_id = lower(apple_health_id)
where apple_health_id is not null
  and apple_health_id <> lower(apple_health_id);

-- If the same user has multiple rows for the same HealthKit UUID after case-folding,
-- keep the earliest row linked and clear the duplicate links to preserve workout data.
with ranked as (
    select
        id,
        row_number() over (
            partition by user_id, lower(apple_health_id)
            order by created_at asc, id asc
        ) as rn
    from public.workouts
    where apple_health_id is not null
)
update public.workouts w
set apple_health_id = null
from ranked r
where w.id = r.id
  and r.rn > 1;

-- Enforce per-user uniqueness for linked Health workouts.
create unique index if not exists idx_workouts_user_apple_health_id_unique
  on public.workouts (user_id, lower(apple_health_id))
  where apple_health_id is not null;
