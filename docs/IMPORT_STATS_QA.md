# Import Stats QA Checklist

This checklist verifies the "Hard Persistence + Import to Stats" fix pack.

---

## 1. Import to Stats (Immediate)

- [ ] Open Settings > Import Workout History
- [ ] Paste or upload a workout log with multiple exercises + warmup sets
- [ ] Click Parse, then Import Workouts
- [ ] Navigate to Stats tab immediately
- [ ] **Verify**: Sessions count increased
- [ ] **Verify**: Total sets count increased
- [ ] **Verify**: Volume shows non-zero value
- [ ] **Verify**: If imported workout is this week, streak may update
- [ ] **Verify**: Weight displays in correct unit (lb/kg as entered)

---

## 2. Persistence After Relaunch

- [ ] After import, force quit the app completely
- [ ] Reopen app
- [ ] Navigate to Stats tab
- [ ] **Verify**: Stats still reflect imported workouts
- [ ] Navigate to History
- [ ] **Verify**: Imported sessions appear in History list
- [ ] Tap on an imported session
- [ ] **Verify**: Exercises and sets display correctly

---

## 3. Sync Round-Trip (Same User)

- [ ] Import workouts while online
- [ ] Go to Settings > Sign Out
- [ ] Sign in with the same email/password
- [ ] Navigate to Stats tab
- [ ] **Verify**: Stats reflect imported workouts
- [ ] Navigate to History
- [ ] **Verify**: Imported sessions appear

---

## 4. Fresh Device Hydration

- [ ] On Device A: Import workouts
- [ ] Wait for sync to complete (check console for `[IMPORT][SYNC]` logs)
- [ ] On Device B (or delete app and reinstall): Login with same email
- [ ] Navigate to Stats tab
- [ ] **Verify**: Stats reflect imported workouts from Device A
- [ ] Navigate to History
- [ ] **Verify**: Imported sessions appear

---

## 5. Auth Flash Check

- [ ] While logged in, force quit the app
- [ ] Cold launch the app
- [ ] **Verify**: Shows "Atlas" splash briefly, then goes to home screen
- [ ] **Verify**: NO flash of login page
- [ ] Sign out
- [ ] Cold launch again
- [ ] **Verify**: Shows "Atlas" splash briefly, then shows login page (correct)

---

## 6. Edge Cases

### Mixed Units Import
- [ ] Import a workout with some exercises in kg, others in lb
- [ ] **Verify**: Each set displays in its original entered unit
- [ ] **Verify**: Session-level unit is inferred from majority

### Bodyweight Exercises
- [ ] Import a workout with bodyweight exercises (no weight, e.g., pull-ups)
- [ ] **Verify**: Sets display without weight (or "—")
- [ ] **Verify**: Reps still count in stats

### Partial Sync Scenario
- [ ] If session exists but exercises/sets are missing (server issue)
- [ ] **Verify**: Stats use session-level totals as fallback
- [ ] **Verify**: Console shows `[STATS][FALLBACK]` log

### Import + Immediate Kill
- [ ] Import workouts
- [ ] Immediately force quit app before sync completes
- [ ] Reopen app
- [ ] **Verify**: Imported workouts still in local history
- [ ] **Verify**: Sync resumes and pushes to server

---

## Console Logs to Verify

During import, check Xcode console for:
```
[IMPORT] Parsed X workout sessions
[IMPORT] Imported: <routine> on <date> (X exercises, Y sets)
[IMPORT] Enqueued X sessions to sync
[IMPORT][SYNC] session=<uuid> exercises=X sets=Y
```

During stats computation:
```
[STATS] StatsStore.updateSessions total=X ended=Y
[STATS] timeframe=week total_sets=X warmup_sets=Y total_volume=Z
```

If fallback is triggered:
```
[STATS][FALLBACK] session=<uuid> using session-level totals: sets=X reps=Y volumeKg=Z
```

---

## Build Verification

```bash
./tools/xcodebuild_local.sh
```

Expected: `BUILD SUCCEEDED`
