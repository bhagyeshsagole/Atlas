-- Store the database-to-Edge-Function webhook configuration in Supabase Vault.
-- Custom ALTER DATABASE parameters require superuser access on hosted projects,
-- while Vault is encrypted and readable by this SECURITY DEFINER trigger.

create or replace function public.notify_friend_activity()
returns trigger
language plpgsql
security definer
set search_path = public, vault
as $$
declare
  webhook_url text;
  webhook_secret text;
  activity_type text;
  summary jsonb;
  sharing_on boolean;
begin
  select decrypted_secret into webhook_url
    from vault.decrypted_secrets
    where name = 'friend_activity_webhook_url'
    order by created_at desc limit 1;
  select decrypted_secret into webhook_secret
    from vault.decrypted_secrets
    where name = 'friend_activity_webhook_secret'
    order by created_at desc limit 1;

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
    url := webhook_url,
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
