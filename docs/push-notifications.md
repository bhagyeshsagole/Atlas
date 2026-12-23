# Push Notifications — Contract & Status (T18)

Audit + phase-1 completion of Atlas remote push. Verified against the codebase
on 2026-07-18, not assumed.

## Audit result (corrects the T18 premise)

The original task premise ("entitlements lack `aps-environment`, no server-side
sender exists") is **out of date**. Actual state:

| Piece | Status | Evidence |
|-------|--------|----------|
| `aps-environment` entitlement | ✅ Present | `Atlas/AtlasDebug.entitlements` = `development` (Debug config), `Atlas/Atlas.entitlements` = `production` (Release config). `Atlas/App/Atlas.entitlements` is a **stale, unused** file — the project references the other two via `CODE_SIGN_ENTITLEMENTS`. |
| `UIBackgroundModes` → `remote-notification` | ✅ Present | `Atlas/Resources/Info.plist` |
| Register + upload APNs token | ✅ Present | `AppDelegate.didRegisterForRemoteNotificationsWithDeviceToken` → `NotificationService.uploadAPNSToken` (upsert into `profiles.apns_token`) |
| Token storage column | ✅ Present | `AtlasCoach/supabase/migrations/004_push_tokens.sql` adds `profiles.apns_token` + index |
| Server sender | ✅ Present | `AtlasCoach/lib/apns.ts` + API routes `send-notification`, `notify-share`, `notify-friend-request`, `notify-friend-activity`; edge fn `Atlas/supabase/functions/notify-friend-activity` |
| Notification categories/actions | ⚠️ Was missing → **added in this task** | `Atlas/Atlas/Services/NotificationCategories.swift` |
| Payload `type` ↔ delegate routing | ⚠️ Partially misaligned → iOS side fixed; server follow-ups below | `NotificationService` delegate |

## Token contract

- Storage: `profiles.apns_token TEXT` (nullable), keyed by `profiles.id` =
  `auth.users.id` (lowercased). Upserted (not updated) so an athlete with no
  `profiles` row yet still gets a token stored.
- Refreshed on every launch (`scheduleAllIfAuthorized` re-calls
  `registerForRemoteNotifications`), so Supabase always holds a current token.
- Bundle id / APNs topic: `com.bhagyesh.Atlas` (prod), `com.bhagyesh.Atlas.dev`
  is the apns2 default in `lib/apns.ts` — confirm topic matches the build's
  bundle id when wiring production.

## Payload contract (what iOS routes on)

The APNs payload carries `aps` plus flat custom keys. The iOS delegate
(`NotificationService.userNotificationCenter(_:didReceive:)`) routes on
`userInfo["type"]` (and, for local notifications, the request `identifier`
prefix). Categories/action buttons come from `aps.category`.

| `type` | Category (`aps.category`) | iOS routing | Custom keys |
|--------|---------------------------|-------------|-------------|
| `coach_message` | `coach-message` | → coach messages | `messageId`, `senderId` |
| `friend_workout` | `friend-workout` | → friend workout | `friendId`, `workoutId?` |
| `friend_meal` | `friend-meal` | → friend meal | `friendId`, `logId?` |
| `friend_request` / `friend_request_accepted` | `friend-request` | → friend requests | — |
| `social_share` | — | (see follow-ups) | `shareType` |
| local `post-workout` | `post-workout` | → add workout details | `workoutStartDate` |
| local `nutrition-reminder` | `nutrition-reminder` | → log meal | — |

Registered categories + their `.foreground` actions live in
`NotificationCategories.swift`. Local notifications set `categoryIdentifier`
directly (`NotificationService`, `SocialNotificationService.fire`).

## Server-side follow-ups (own session — server sender not touched here)

These are the remaining alignment fixes on the **server** so remote pushes route
and show action buttons like local ones:

1. **Coach message push omits `type`.** `AtlasCoach/app/api/send-notification/route.ts`
   sends `{ messageId, senderId }` but no `type`, so the iOS delegate can't route
   a tapped coach-message push to the messages screen. Add
   `type: "coach_message"`.
2. **Set `aps.category`** on every push so action buttons render. `lib/apns.ts`
   currently never sets `category`. Map: coach → `coach-message`,
   friend workout → `friend-workout`, friend meal → `friend-meal`,
   friend request → `friend-request`. (Use the values in the table above.)
3. **`social_share`** has no iOS route yet. Either drop it in favor of the
   `friend_workout`/`friend_meal` types the `notify-friend-activity` sender
   already emits, or add an `onSocialShareTap` callback + a `social-share`
   category on the iOS side.
4. **Include `workoutId`** in `notify-friend-activity` payloads (currently only
   `friendId`) so a tapped friend-workout push can open the specific workout
   rather than the friend's profile.

## Testing (physical device — user runs)

Local categories/actions are verifiable on device: trigger the local
`post-workout` / `nutrition-reminder` notifications (DEBUG menu → Test
notifications) and confirm the action buttons ("Add Details" / "Log a Meal")
appear on long-press and open the app to the right screen. Remote pushes need
the server `aps.category` change above to show buttons; until then they deliver
and route on tap via `type`.
