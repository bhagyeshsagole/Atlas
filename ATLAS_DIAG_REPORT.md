# Atlas Diagnostic Report

Generated: 2026-01-22

---

## 1) Repo Context (Git + Paths)

**Git Root:** `/Users/bhagyeshsagole/dev/Atlas`

**Git Status:**
```
## main...origin/main
 M Atlas/AtlasApp.swift
 M Atlas/FriendDetailView.swift
 M Atlas/FriendHistoryService.swift
 M Atlas/FriendsModels.swift
 M Atlas/FriendsService.swift
 M Atlas/FriendsStore.swift
 M Atlas/FriendsView.swift
 M Atlas/Data/SyncService.swift
 M Atlas/Models/HistoryModels.swift
 M Atlas/StatsStore.swift
 ... (40+ modified files)
?? supabase/migrations/20270122_01_friends_leaderboard_compare_units_snapshot.sql
?? supabase/migrations/20270122_02_friends_visibility_units.sql
?? supabase/migrations/20270123_01_auth_delete_friend_visibility_fix.sql
?? supabase/migrations/20270123_02_friend_compare_leaderboard_display_unit.sql
?? supabase/migrations/20270123_03_profiles_rls_friend_summaries_invoker.sql
```

**Last Commit:** `8d0b1f0 pre supa`

**Swift Files:** 156 files

**Migrations (last 12):**
| File | Date Modified |
|------|---------------|
| 20270111_atlas_core.sql | Jan 11 |
| 20270116_01_soft_delete_columns.sql | Jan 16 |
| 20270116_02_friend_summaries_view.sql | Jan 16 |
| 20270116_03_sync_schema_overhaul.sql | Jan 18 |
| 20270118_01_friend_summaries_cache_reload.sql | Jan 18 |
| 20270118_02_friend_summaries_from_friends.sql | Jan 18 |
| 20270118_03_friend_summaries_minimal.sql | Jan 18 |
| 20270118_04_delete_workout_session_graph.sql | Jan 19 |
| 20270122_01_friends_leaderboard_compare_units_snapshot.sql | Jan 22 |
| 20270122_02_friends_visibility_units.sql | Jan 22 |
| 20270123_01_auth_delete_friend_visibility_fix.sql | Jan 22 |
| 20270123_02_friend_compare_leaderboard_display_unit.sql | Jan 22 |
| 20270123_03_profiles_rls_friend_summaries_invoker.sql | Jan 22 |

---

## 2) iOS File Map (Friends/Stats/History/Units)

### Friends System

| File | Key Symbols | Purpose |
|------|-------------|---------|
| `Atlas/FriendsService.swift:80` | `friend_summaries` | Fetches friends list from view |
| `Atlas/FriendsService.swift:122` | `get_friends_leaderboard` RPC | Fetches leaderboard entries |
| `Atlas/FriendHistoryService.swift:16` | `get_friend_compare` RPC | Fetches compare stats for friend detail |
| `Atlas/FriendsStore.swift` | `friends`, `leaderboard`, `leaderboardError` | State management for friends UI |
| `Atlas/FriendsView.swift` | `leaderboardCard`, `sortedLeaderboardEntries` | Renders leaderboard with 3 modes |
| `Atlas/FriendDetailView.swift` | `compareDisplay`, `model.compareRPC` | Renders Me vs Friend comparison |
| `Atlas/FriendDetailModel.swift` | `compareSnapshot`, `compareRPC` | Fetches both client-side and RPC compare |

**Key Finding:** FriendsStore.refreshAll() fetches friends first (critical), then requests, then leaderboard (non-critical). If leaderboard RPC fails, it sets `leaderboardError` but does NOT block friends list rendering.

### Stats System

| File | Key Symbols | Purpose |
|------|-------------|---------|
| `Atlas/StatsStore.swift` | `latestSessions`, `updateSessions()` | Computes stats from WorkoutSession array |
| `Atlas/StatsStore.swift:108-127` | `computeWorkload()` | Iterates `session.exercises[].sets[]` for volume/sets/reps |
| `Atlas/StatsMetricEngine.swift` | Metric computation helpers | Additional metric calculations |
| `Atlas/StatsDashboardStore.swift` | Dashboard state | UI state for stats dashboard |
| `Atlas/StatsView.swift` | Stats rendering | Displays computed metrics |

**Key Finding:** Stats uses `WorkoutSession` objects from SwiftData. It iterates `session.exercises` and `exercise.sets` to compute volume. If sets are not pulled from server (e.g., due to missing `updated_at` column), stats will show 0.

### History / Session Detail

| File | Key Symbols | Purpose |
|------|-------------|---------|
| `Atlas/SessionHistoryDetailSheetView.swift:117-150` | `SessionDetailVM` | Renders session with preferredUnit |
| `Atlas/SessionHistoryDetailSheetView.swift:143` | `WeightFormatter.format()` | Formats weight using preferredUnit |
| `Atlas/SessionHistoryDetailSheetView.swift:122` | `WorkoutSessionFormatter.volumeString()` | Formats volume |
| `Atlas/Models/HistoryModels.swift:196-214` | `SetLog.displayWeight()` | Uses enteredWeight/enteredUnit snapshot |

**Key Finding:** History detail uses `preferredUnit` (passed from caller) and `WeightFormatter`. The `SetLog.displayWeight()` method checks for `enteredWeight` snapshot first, then falls back to converting `weightKg`.

### Units System

| File | Key Symbols | Purpose |
|------|-------------|---------|
| `Atlas/SettingsView.swift:37` | `@AppStorage("weightUnit")` | Source of truth in UserDefaults |
| `Atlas/Models/HistoryModels.swift:114-122` | `WorkoutSession.weightUnit`, `displayUnit` | Per-session unit (frozen at log time) |
| `Atlas/Models/HistoryModels.swift:150-154` | `SetLog.enteredUnitRaw`, `enteredWeight` | Per-set snapshot |
| `Atlas/DesignSystem/WeightFormatter.swift` | `WeightFormatter.format()` | Formats weight with unit conversion |
| `Atlas/Data/SyncService.swift` | `weightUnit`, `displayUnit`, `enteredUnit`, `enteredWeight` | Sync DTOs include unit fields |

**Key Finding:**
- User preference: `@AppStorage("weightUnit")` defaults to `"lb"`
- Session-level: `weightUnitRaw`/`displayUnitRaw` stored per session
- Set-level: `enteredWeight` + `enteredUnitRaw` for snapshot
- Backend stores canonical `weight_kg`; UI should convert for display

---

## 3) Supabase Inventory (Read-Only SQL)

Paste this SQL into Supabase SQL Editor to inspect schema:

```sql
-- Atlas Diagnostic SQL (READ-ONLY)
-- Paste into Supabase SQL Editor

select jsonb_build_object(
  'auth_uid', auth.uid(),
  'timestamp', now()
) as context;

-- Check friend_summaries view
select jsonb_build_object(
  'friend_summaries_exists', exists(
    select 1 from information_schema.views
    where table_schema = 'public' and table_name = 'friend_summaries'
  ),
  'friend_summaries_columns', (
    select jsonb_agg(column_name)
    from information_schema.columns
    where table_schema = 'public' and table_name = 'friend_summaries'
  )
) as friend_summaries_info;

-- Check key table columns
select jsonb_build_object(
  'workout_sessions_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'workout_sessions'
  ),
  'session_exercises_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'session_exercises'
  ),
  'session_sets_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'session_sets'
  ),
  'set_logs_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'set_logs'
  ),
  'friends_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'friends'
  ),
  'profiles_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
  )
) as table_columns;

-- Check for critical columns
select jsonb_build_object(
  'session_sets_has_updated_at', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'session_sets' and column_name = 'updated_at'
  ),
  'session_exercises_has_updated_at', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'session_exercises' and column_name = 'updated_at'
  ),
  'workout_sessions_has_detail_text', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'workout_sessions' and column_name = 'detail_text'
  ),
  'workout_sessions_has_display_unit', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'workout_sessions' and column_name = 'display_unit'
  ),
  'session_sets_has_entered_weight', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'session_sets' and column_name = 'entered_weight'
  )
) as critical_columns;

-- Check RLS status
select jsonb_build_object(
  'profiles_rls', (select relrowsecurity from pg_class where relname = 'profiles'),
  'workout_sessions_rls', (select relrowsecurity from pg_class where relname = 'workout_sessions'),
  'session_sets_rls', (select relrowsecurity from pg_class where relname = 'session_sets'),
  'friends_rls', (select relrowsecurity from pg_class where relname = 'friends'),
  'friend_requests_rls', (select relrowsecurity from pg_class where relname = 'friend_requests')
) as rls_status;

-- Check RPC functions exist
select jsonb_build_object(
  'get_friends_leaderboard', exists(
    select 1 from pg_proc where proname = 'get_friends_leaderboard'
  ),
  'get_friend_compare', exists(
    select 1 from pg_proc where proname = 'get_friend_compare'
  ),
  'is_friend', exists(
    select 1 from pg_proc where proname = 'is_friend'
  ),
  'respond_friend_request', exists(
    select 1 from pg_proc where proname = 'respond_friend_request'
  ),
  'calc_streaks', exists(
    select 1 from pg_proc where proname = 'calc_streaks'
  )
) as rpc_functions;

-- Sample friend_summaries (limit 5)
select * from public.friend_summaries limit 5;

-- Sample friend_requests for current user
select * from public.friend_requests
where from_user = auth.uid() or to_user = auth.uid()
limit 5;

-- Sample friends edges for current user
select * from public.friends
where user_a = auth.uid() or user_b = auth.uid()
limit 10;

-- Check policies on key tables
select schemaname, tablename, policyname, permissive, roles, cmd, qual
from pg_policies
where schemaname = 'public'
  and tablename in ('profiles', 'workout_sessions', 'session_sets', 'friends', 'friend_requests')
order by tablename, policyname;
```

---

## 4) Friend Visibility Diagnosis

Based on code paths and schema:

1. **Friends list renders from `friend_summaries` alone** - Yes. `FriendsService.fetchFriends()` queries `friend_summaries` view directly. If view returns rows, UI should render. The view uses `security_invoker = true` and filters by `auth.uid()` via CTE.

2. **Leaderboard failure can block rendering** - **No.** `FriendsStore.refreshAll()` catches leaderboard errors separately and sets `leaderboardError` without affecting `friends` array. Leaderboard is marked as "non-critical."

3. **Friend detail compare depends on RPC** - Yes. `FriendDetailModel.refresh()` calls both `service.compareSnapshot()` (client-side) and `service.fetchCompareRPC()`. The RPC is wrapped in `Task { try? ... }` so failure returns nil but doesn't crash.

4. **Viewer-scoping enforced by view** - Yes. The `friend_summaries` view CTE filters: `where user_a = auth.uid()` and `where user_b = auth.uid()`. This requires `auth.uid()` to be non-null and to have friends edges.

5. **Most likely reason SQL shows 2 rows but UI shows none:**
   - **Profiles RLS blocking join**: The view joins `public.profiles` to get username. If `profiles` has RLS enabled and the policy blocks reading friend profiles, the join fails silently or returns nulls.
   - **Migration not applied**: The latest `20270123_03_profiles_rls_friend_summaries_invoker.sql` adds proper profiles RLS policies allowing friends to read each other. If not applied, friends can't see each other's profiles.
   - **PostgREST schema cache stale**: After migration, `notify pgrst, 'reload schema'` must execute. If cache is stale, new columns/views aren't visible.

---

## 5) Stats Persistence Diagnosis

### Data Source
`StatsStore.updateSessions([WorkoutSession])` receives sessions from HistoryStore or sync. It then calls `computeWorkload()` which iterates:
```swift
for session in sessions {
    for exercise in session.exercises {
        for set in exercise.sets where set.deletedAt == nil {
            // accumulate volume, sets, reps
        }
    }
}
```

### Pull Query That Fails
The sync pull uses cursor-based pagination with `updated_at`:
```swift
// SyncService.swift:1027
query = query.gt("updated_at", value: cursor)
let ordered = query.order("updated_at", ascending: true)
```

If `session_exercises` or `session_sets` tables lack `updated_at` column, the query fails with:
- `column "updated_at" does not exist`
- Or silently returns 0 rows

### Why Stats Go Blank After Device Restore
1. Device restore wipes SwiftData (local sessions/exercises/sets)
2. App calls `hydrateFromServer()` which pulls:
   - `workout_sessions` → succeeds (has `updated_at`)
   - `session_exercises` → fails if missing `updated_at` → 0 exercises
   - `session_sets` / `set_logs` → fails if missing `updated_at` → 0 sets
3. Sessions exist but have empty `exercises` array
4. `StatsStore.computeWorkload()` finds no sets → volume = 0, sets = 0

### Log Patterns to Look For
```
[SYNC][HYDRATE] fetched 0 session_exercises
[SYNC][HYDRATE] session_exercises fetch failed: ...
[SYNC][HYDRATE] fetched 0 session_sets
[STATS] timeframe=week total_sets=0 warmup_sets=0 total_volume=0
```

---

## 6) Units Diagnosis

### Source of Truth
- **User Preference**: `@AppStorage("weightUnit")` in `SettingsView.swift:37`, defaults to `"lb"`
- **Stored in**: `UserDefaults.standard` under key `"weightUnit"`

### How History Formatting Decides kg vs lb
1. `SessionHistoryDetailSheetView` receives `preferredUnit: WorkoutUnits` from caller
2. `SessionDetailVM` uses `WeightFormatter.format(set.weightKg ?? 0, unit: preferredUnit)`
3. `WeightFormatter` converts: if unit == .lb, multiply kg by 2.20462

### Backend Storage
- Backend **always** stores `weight_kg` (canonical kg)
- New columns: `entered_weight` + `entered_unit` capture what user typed
- `display_unit` on `workout_sessions` captures unit at log time

### Why History Shows kg When Settings = lb
If `SetLog.enteredWeight` is nil (legacy data), the `displayWeightText()` method falls back to:
```swift
guard let kg = weightKg else { return "—" }
return String(format: "%.1f kg", kg)  // Always shows "kg"!
```

**Bug**: The fallback hardcodes "kg" instead of using user's preferred unit.

### Minimal Fix Strategy
1. `SetLog.displayWeightText()` should accept a `preferredUnit` parameter
2. For legacy sets (enteredWeight == nil), convert weightKg to preferredUnit and show that unit label
3. For new sets (enteredWeight != nil), show enteredWeight with enteredUnit (snapshot)

---

## 7) Concrete Diff Targets (No Code Yet)

### Supabase (SQL Migrations)

- [ ] Ensure `session_exercises.updated_at` column exists with default
- [ ] Ensure `session_sets.updated_at` column exists with default (or use `created_at` as fallback)
- [ ] Ensure `profiles` RLS allows friends to read each other (policy `profiles_select_self_or_friend`)
- [ ] Ensure `friend_summaries` view uses `security_invoker = true`
- [ ] Ensure `get_friends_leaderboard` RPC exists and accepts `mode` + `window_days` params
- [ ] Ensure `get_friend_compare` RPC returns all expected columns
- [ ] Run `notify pgrst, 'reload schema'` after any migration

### iOS Sync (Fallback + Robustness)

- [ ] `SyncService.pullTable()`: if `updated_at` column missing, fall back to `created_at` ordering
- [ ] `SyncService.pullSessionSets()`: catch column-missing errors and retry with `created_at`
- [ ] Add defensive logging when pull returns 0 rows unexpectedly
- [ ] Consider full re-pull if exercises/sets count is 0 but sessions exist

### iOS UI (Friends + Units)

- [ ] `FriendsView`: Already handles `leaderboardError` gracefully - verify error message shows
- [ ] `FriendDetailView`: Already falls back to client-side compare if RPC returns nil - verify fallback works
- [ ] `SetLog.displayWeightText()`: Fix fallback to use preferred unit instead of hardcoded "kg"
- [ ] `SessionHistoryDetailSheetView`: Ensure `preferredUnit` is passed correctly from caller
- [ ] History list views: Verify they pass user's unit preference when displaying weights

---

## 8) SQL Block (Copy-Paste Ready)

```sql
-- Atlas Diagnostic SQL (READ-ONLY)
-- Paste into Supabase SQL Editor

select jsonb_build_object(
  'auth_uid', auth.uid(),
  'timestamp', now()
) as context;

-- Check friend_summaries view
select jsonb_build_object(
  'friend_summaries_exists', exists(
    select 1 from information_schema.views
    where table_schema = 'public' and table_name = 'friend_summaries'
  ),
  'friend_summaries_columns', (
    select jsonb_agg(column_name)
    from information_schema.columns
    where table_schema = 'public' and table_name = 'friend_summaries'
  )
) as friend_summaries_info;

-- Check key table columns
select jsonb_build_object(
  'workout_sessions_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'workout_sessions'
  ),
  'session_exercises_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'session_exercises'
  ),
  'session_sets_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'session_sets'
  ),
  'set_logs_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'set_logs'
  ),
  'friends_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'friends'
  ),
  'profiles_columns', (
    select jsonb_agg(column_name) from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
  )
) as table_columns;

-- Check for critical columns
select jsonb_build_object(
  'session_sets_has_updated_at', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'session_sets' and column_name = 'updated_at'
  ),
  'session_exercises_has_updated_at', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'session_exercises' and column_name = 'updated_at'
  ),
  'workout_sessions_has_detail_text', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'workout_sessions' and column_name = 'detail_text'
  ),
  'workout_sessions_has_display_unit', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'workout_sessions' and column_name = 'display_unit'
  ),
  'session_sets_has_entered_weight', exists(
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'session_sets' and column_name = 'entered_weight'
  )
) as critical_columns;

-- Check RLS status
select jsonb_build_object(
  'profiles_rls', (select relrowsecurity from pg_class where relname = 'profiles'),
  'workout_sessions_rls', (select relrowsecurity from pg_class where relname = 'workout_sessions'),
  'session_sets_rls', (select relrowsecurity from pg_class where relname = 'session_sets'),
  'friends_rls', (select relrowsecurity from pg_class where relname = 'friends'),
  'friend_requests_rls', (select relrowsecurity from pg_class where relname = 'friend_requests')
) as rls_status;

-- Check RPC functions exist
select jsonb_build_object(
  'get_friends_leaderboard', exists(
    select 1 from pg_proc where proname = 'get_friends_leaderboard'
  ),
  'get_friend_compare', exists(
    select 1 from pg_proc where proname = 'get_friend_compare'
  ),
  'is_friend', exists(
    select 1 from pg_proc where proname = 'is_friend'
  ),
  'respond_friend_request', exists(
    select 1 from pg_proc where proname = 'respond_friend_request'
  ),
  'calc_streaks', exists(
    select 1 from pg_proc where proname = 'calc_streaks'
  )
) as rpc_functions;

-- Sample friend_summaries (limit 5)
select * from public.friend_summaries limit 5;

-- Sample friend_requests for current user
select * from public.friend_requests
where from_user = auth.uid() or to_user = auth.uid()
limit 5;

-- Sample friends edges for current user
select * from public.friends
where user_a = auth.uid() or user_b = auth.uid()
limit 10;

-- Check policies on key tables
select schemaname, tablename, policyname, permissive, roles, cmd, qual
from pg_policies
where schemaname = 'public'
  and tablename in ('profiles', 'workout_sessions', 'session_sets', 'friends', 'friend_requests')
order by tablename, policyname;
```

---

**End of Report**
