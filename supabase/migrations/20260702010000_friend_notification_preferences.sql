-- Fix a silent bug: SocialNotificationService.swift's loadFriendPrefs() /
-- updateFriendPref() already read and write public.friend_notification_preferences
-- (per-friend mute + workout/meal toggles), but no migration ever created this
-- table — every call has been failing silently (wrapped in `try?`), so
-- per-friend notification muting has never actually worked in production.

create table if not exists public.friend_notification_preferences (
    user_id                uuid not null references auth.users(id) on delete cascade,
    friend_id              uuid not null references auth.users(id) on delete cascade,
    workout_notifications  boolean not null default true,
    meal_notifications     boolean not null default true,
    muted                  boolean not null default false,
    updated_at             timestamptz not null default now(),
    primary key (user_id, friend_id)
);

alter table public.friend_notification_preferences enable row level security;

-- Each user manages only their own preferences about a given friend —
-- these are "how do I want to hear about this friend", not the friend's own settings.
drop policy if exists "friend_notification_preferences: own row"
    on public.friend_notification_preferences;
create policy "friend_notification_preferences: own row" on public.friend_notification_preferences
    for all
    using (user_id = auth.uid())
    with check (user_id = auth.uid());

create index if not exists idx_friend_notification_preferences_user
    on public.friend_notification_preferences (user_id);
