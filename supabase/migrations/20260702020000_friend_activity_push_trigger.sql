-- Background push for friend workouts/meals — the piece SocialNotificationService.swift
-- flagged as a TODO ("needs a Supabase Edge Function that listens to
-- workouts/food_logs INSERT and calls APNs for each friend"). Implemented as
-- a DB trigger + pg_net webhook to AtlasCoach's existing APNs-sending
-- infrastructure (app/api/notify-friend-activity/route.ts), instead of a new
-- Edge Function, so it reuses the APNs credentials/client that already work
-- for coach messages/shares/friend-requests rather than duplicating them.
--
-- The trigger:
--   1. Respects the sharer's outbound privacy toggle (share_workouts/share_meals,
--      see 20260702030000_friend_sharing_privacy.sql) — if off, no webhook fires.
--   2. Passes the summary fields (workout type/title/duration, or meal
--      type/calories/protein) so the recipient's push reads like
--      "Alex finished a workout — Strength training · 2h 15m".
--
-- ⚠️ Inert until configured — this trigger fires but no-ops (see IF NULL
-- check below) until you run, once, in the SQL editor:
--
--   ALTER DATABASE postgres SET app.settings.atlascoach_url = 'https://<your-real-AtlasCoach-domain>';
--   ALTER DATABASE postgres SET app.settings.friend_activity_webhook_secret = '<a random secret you generate>';
--
-- ...and set the same secret as FRIEND_ACTIVITY_WEBHOOK_SECRET in AtlasCoach's
-- deployment env. There's no real AtlasCoach production URL anywhere in this
-- repo yet (see Config.coachAPIURL in the iOS app — same gap), so this
-- couldn't be pre-filled.

create extension if not exists pg_net with schema extensions;

create or replace function public.notify_friend_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  webhook_url    text := current_setting('app.settings.atlascoach_url', true);
  webhook_secret text := current_setting('app.settings.friend_activity_webhook_secret', true);
  activity_type  text;
  summary        jsonb;
  sharing_on     boolean;
begin
  if webhook_url is null or webhook_url = '' or webhook_secret is null or webhook_secret = '' then
    return new; -- not configured yet — no-op, never blocks the insert
  end if;

  if tg_table_name = 'workouts' then
    activity_type := 'workout';
    sharing_on    := public.shares_workouts(new.user_id);
    summary := jsonb_build_object(
      'id', new.id,
      'workoutType', new.workout_type,
      'title', new.title,
      'durationSeconds', new.duration_seconds
    );
  elsif tg_table_name = 'food_logs' then
    activity_type := 'meal';
    sharing_on    := public.shares_meals(new.user_id);
    summary := jsonb_build_object(
      'id', new.id,
      'mealType', new.meal_type,
      'calories', new.calories,
      'proteinG', new.protein_g
    );
  else
    return new;
  end if;

  if not sharing_on then
    return new; -- owner has this category private — don't push friends
  end if;

  -- Fire-and-forget async HTTP call — never blocks or fails the triggering insert.
  perform extensions.http_post(
    url := webhook_url || '/api/notify-friend-activity',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', webhook_secret),
    body := jsonb_build_object('userId', new.user_id, 'activityType', activity_type, 'summary', summary)
  );

  return new;
end;
$$;

drop trigger if exists trg_notify_friend_activity_workouts on public.workouts;
create trigger trg_notify_friend_activity_workouts
  after insert on public.workouts
  for each row execute function public.notify_friend_activity();

drop trigger if exists trg_notify_friend_activity_food_logs on public.food_logs;
create trigger trg_notify_friend_activity_food_logs
  after insert on public.food_logs
  for each row execute function public.notify_friend_activity();
