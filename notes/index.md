## Notes Index

- **Privacy manifest:** `Atlas/Resources/PrivacyInfo.xcprivacy` (ensure target membership remains in Xcode).
- **Permission strings & config:** `Atlas/Resources/Info.plist` (URL schemes + Supabase keys); the runtime info is now centralized under `Atlas/Resources`.
- **Reviewer access:** Demo mode still lives in `Atlas/Features/Auth/AuthGateView.swift` (look for “Continue in Demo Mode”).
- **App review template:** `notes/app_review_notes_template.md` (update it before submission with steps, contacts, and demo credentials).
- **Data/history wiring:** The SwiftData container is built in `Atlas/App/AtlasApp.swift`; persistence helpers live in `Atlas/Data/Stores/HistoryStore.swift` (session lifecycle) plus `Atlas/Data/Stores/RoutineStore.swift` and `Atlas/Data/Stores/ExerciseNotesStore.swift`.
- **Stats/coverage:** Stats UI and models are under `Atlas/Features/Stats/`; the coverage logic lives in `Atlas/Features/Stats/MuscleCoverageScoring.swift` and the stores in `Atlas/Data/Stores/StatsStore.swift` / `StatsDashboardStore.swift`.
- **Sync (Supabase):** Credentials/config live in `Atlas/Services/Supabase/SupabaseConfig.swift`; the sync outbox model is `Atlas/Data/Sync/SyncModels.swift` and the sync pipeline runs through `Atlas/Data/Sync/SyncService.swift`, `Atlas/Data/Sync/CloudSyncService.swift`, and `Atlas/Data/Sync/CloudSyncCoordinator.swift`. History pushes originate from `Atlas/Data/Stores/HistoryStore.swift`, while routines go through `Atlas/Data/Stores/RoutineStore.swift`.
- **Server contracts:** Edge/Import helpers live in `Atlas/Services/Supabase/EdgeFunctionClient.swift`, `Atlas/Services/Supabase/ImportParseService.swift`, and `Atlas/Services/Supabase/DTOs/..` (friend history + sync RPCs); friend compare DTOs are under `Atlas/Services/Supabase/DTOs/FriendHistoryModels.swift`.
- **Supabase SQL:** All migrations and helper scripts now live in `supabase/migrations/` and `supabase/sql/` (added the legacy scripts from `Atlas/`).

### Quick answers
1. **Where do I change Import History parsing?** `Atlas/Features/History/Import/HistoryImportParser.swift` defines the local parser and `Atlas/Services/Networking/HistoryImportService.swift` handles persistence/SwiftData imports.
2. **Where do I change Session UI pills/notes?** Session flows live under `Atlas/Features/Session/` (e.g., `WorkoutSessionView.swift`, `ExerciseNotesSheet.swift`, `SetEntrySheet.swift`), while shared pill controls sit in `Atlas/UIComponents/Pills/` and the exercise notes helpers stay in `Atlas/Features/Session/ExerciseNoteEditor.swift`.
3. **Where do I change Friends compare?** Review `Atlas/Features/Friends/FriendDetailView.swift` + `FriendDetailModel.swift`, and the backend data from `Atlas/Services/Supabase/FriendHistoryService.swift` plus DTOs in `Atlas/Services/Supabase/DTOs/FriendHistoryModels.swift` / `FriendSessionBundle.swift`.
4. **Where do I change Sync pull/push?** Look at `Atlas/Data/Sync/SyncService.swift`, `Atlas/Data/Sync/CloudSyncService.swift`, and `Atlas/Data/Sync/CloudSyncCoordinator.swift`. `HistoryStore.swift` and `RoutineStore.swift` enqueue push work, while `Atlas/Services/Supabase/` contains the RPC helpers the sync layer calls.
