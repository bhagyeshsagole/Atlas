-- Server-side friend notification preferences used by the APNs delivery route.
-- The iOS toggles already write these columns, but they did not exist in the
-- app's migration history, causing the updates and route query to fail.

alter table public.profiles
  add column if not exists notify_friend_workouts boolean not null default true,
  add column if not exists notify_friend_meals boolean not null default true;

-- Repair the deployed trigger function: pg_net exposes `net.http_post`, not
-- `extensions.http_post`. Include the row id so notification taps can open the
-- exact workout.
create or replace function public.notify_friend_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  webhook_url text := current_setting('app.settings.atlascoach_url', true);
  webhook_secret text := current_setting('app.settings.friend_activity_webhook_secret', true);
  activity_type text;
  summary jsonb;
  sharing_on boolean;
begin
  if webhook_url is null or webhook_url = '' or webhook_secret is null or webhook_secret = '' then
    return new;
  end if;

  if tg_table_name = 'workouts' then
    activity_type := 'workout';
    sharing_on := public.shares_workouts(new.user_id);
    summary := jsonb_build_object(
      'id', new.id,
      'workoutType', new.workout_type,
      'title', new.title,
      'durationSeconds', new.duration_seconds
    );
  elsif tg_table_name = 'food_logs' then
    activity_type := 'meal';
    sharing_on := public.shares_meals(new.user_id);
    summary := jsonb_build_object(
      'id', new.id,
      'mealType', new.meal_type,
      'calories', new.calories,
      'proteinG', new.protein_g
    );
  else
    return new;
  end if;

  if not sharing_on then return new; end if;

  perform net.http_post(
    url := webhook_url || '/notify-friend-activity',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-webhook-secret', webhook_secret
    ),
    body := jsonb_build_object(
      'userId', new.user_id,
      'activityType', activity_type,
      'summary', summary
    )
  );
  return new;
end;
$$;

notify pgrst, 'reload schema';
