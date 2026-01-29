import Foundation
import Combine
import SwiftData
import Supabase
import PostgREST

// MARK: - Remote DTOs

struct RemoteSessionRow: Codable {
    let id: UUID
    let userId: UUID
    let localId: String?
    let routineLocalId: String?
    let routineTitle: String
    let weightUnit: String?
    let volumeValue: Double?
    let displayUnit: String?
    let startedAt: Date?
    let endedAt: Date?
    let totalSets: Int
    let totalReps: Int
    let totalVolumeKg: Double
    let detailText: String?
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case localId = "local_id"
        case routineLocalId = "routine_local_id"
        case routineTitle = "routine_title"
        case weightUnit = "weight_unit"
        case volumeValue = "volume_value"
        case displayUnit = "display_unit"
        case startedAt = "started_at"
        case endedAt = "ended_at"
        case totalSets = "total_sets"
        case totalReps = "total_reps"
        case totalVolumeKg = "total_volume_kg"
        case detailText = "detail_text"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteExerciseRow: Codable {
    let id: UUID
    let sessionId: UUID
    let userId: UUID
    let localId: String?
    let exerciseName: String
    let sortOrder: Int
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case sessionId = "session_id"
        case userId = "user_id"
        case localId = "local_id"
        case exerciseName = "exercise_name"
        case sortOrder = "sort_order"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteSetRow: Codable {
    let id: UUID
    let sessionExerciseId: UUID
    let userId: UUID
    let localId: String?
    let performedAt: Date
    let weightKg: Double
    let reps: Int
    let weightUnit: String?
    let enteredUnit: String?
    let enteredWeight: Double?
    let tag: String?
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case sessionExerciseId = "session_exercise_id"
        case userId = "user_id"
        case localId = "local_id"
        case performedAt = "performed_at"
        case weightKg = "weight_kg"
        case reps
        case weightUnit = "weight_unit"
        case enteredUnit = "entered_unit"
        case enteredWeight = "entered_weight"
        case tag
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteSessionSetRow: Codable {
    let id: UUID
    let sessionId: UUID
    let exerciseId: UUID
    let userId: UUID
    let localId: String?
    let weightKg: Double
    let reps: Int
    let isWarmup: Bool?
    let isBodyweight: Bool?
    let weightUnit: String?
    let enteredUnit: String?
    let enteredWeight: Double?
    let createdAt: Date
    let updatedAt: Date?
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case sessionId = "session_id"
        case exerciseId = "exercise_id"
        case userId = "user_id"
        case localId = "local_id"
        case weightKg = "weight_kg"
        case reps
        case isWarmup = "is_warmup"
        case isBodyweight = "is_bodyweight"
        case weightUnit = "weight_unit"
        case enteredUnit = "entered_unit"
        case enteredWeight = "entered_weight"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteSessionSetTagRow: Codable {
    let id: UUID
    let setId: UUID
    let userId: UUID
    let tag: String
    let createdAt: Date
    let updatedAt: Date?
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case setId = "set_id"
        case userId = "user_id"
        case tag
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteRoutineRow: Codable {
    let id: UUID
    let userId: UUID
    let localId: String?
    let ownerUserId: UUID?
    let groupId: String
    let title: String
    let isCoachSuggested: Bool
    let sortIndex: Int?
    let payload: RoutinePayload?
    let deletedAt: Date?
    let createdAt: Date
    let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case localId = "local_id"
        case ownerUserId = "owner_user_id"
        case groupId = "group_id"
        case title
        case isCoachSuggested = "is_coach_suggested"
        case sortIndex = "sort_index"
        case payload
        case deletedAt = "deleted_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct RoutinePayload: Codable {
    let workouts: [RoutineWorkoutPayload]
    let summary: String
    let expiresOnCompletion: Bool
    let generatedForRange: StatsLens?
    let coachName: String?
    let coachPlanId: UUID?
    let source: RoutineSource
}

struct RoutineWorkoutPayload: Codable {
    let id: UUID
    let name: String
    let wtsText: String
    let repsText: String
}

struct RemoteRoutineExerciseRow: Codable {
    let id: UUID
    let userId: UUID
    let routineId: UUID
    let routineLocalId: String?
    let localId: String?
    let exerciseName: String
    let sortOrder: Int
    let sortIndex: Int?
    let deletedAt: Date?
    let createdAt: Date
    let updatedAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case routineId = "routine_id"
        case routineLocalId = "routine_local_id"
        case localId = "local_id"
        case exerciseName = "exercise_name"
        case sortOrder = "sort_order"
        case sortIndex = "sort_index"
        case deletedAt = "deleted_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
    }
}

struct RemoteRoutineGroupRow: Codable {
    let userId: UUID
    let groupId: String
    let displayName: String?
    let hidden: Bool
    let updatedAt: Date
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case groupId = "group_id"
        case displayName = "display_name"
        case hidden
        case updatedAt = "updated_at"
        case createdAt = "created_at"
    }
}

struct RemoteExerciseNoteRow: Codable {
    let id: UUID
    let userId: UUID
    let localId: String?
    let exerciseKey: String
    let displayName: String
    let noteText: String
    let createdAt: Date
    let updatedAt: Date
    let deletedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case localId = "local_id"
        case exerciseKey = "exercise_key"
        case displayName = "display_name"
        case noteText = "note_text"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
    }
}

struct RemoteUserSettingsRow: Codable {
    let userId: UUID
    let weightUnit: String?
    let pinnedExercises: [String]?
    let statsShowMinimums: Bool?
    let statsShowMuscles: Bool?
    let statsShowSections: Bool?
    let statsShowAlerts: Bool?
    let updatedAt: Date
    let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case weightUnit = "weight_unit"
        case pinnedExercises = "pinned_exercises"
        case statsShowMinimums = "stats_show_minimums"
        case statsShowMuscles = "stats_show_muscles"
        case statsShowSections = "stats_show_sections"
        case statsShowAlerts = "stats_show_alerts"
        case updatedAt = "updated_at"
        case createdAt = "created_at"
    }
}

struct SessionGraphPayload: Codable {
    let session: RemoteSessionRow
    let exercises: [RemoteExerciseRow]
    let sets: [RemoteSetRow]
}

struct RoutineSyncPayload: Codable {
    let routines: [RemoteRoutineRow]
    let routineExercises: [RemoteRoutineExerciseRow]
    let routineGroups: [RemoteRoutineGroupRow]
}

struct RoutineDeletePayload: Codable {
    let routine: RemoteRoutineRow
    let routineExercises: [RemoteRoutineExerciseRow]
}

struct SettingsPayload: Codable {
    let settings: RemoteUserSettingsRow
}

private enum OutboxEntity: String {
    case session
    case routineAll
    case routineDelete
    case settings
    case friendRequest
    case friendAccept
    case friendRemove
    case exerciseNote
}

enum SyncStatus: Equatable {
    case idle
    case hydrating
    case pushing
    case ready
    case error(String)
}

// MARK: - Sync Service

@MainActor
final class SyncService: ObservableObject {
    private let modelContext: ModelContext
    private weak var routineStore: RoutineStore?
    private weak var historyStore: HistoryStore?
    private weak var authStore: AuthStore?
    private weak var notesStore: ExerciseNotesStore?
    private let userKey: String
    private let scopedUserId: String?
    private let isoEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let isoDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    @Published private(set) var syncState: SyncStatus = .idle
    private var isSyncing = false
    private var lastSyncTrigger: Date?
    private var didRetryGraphPull = false

    private let cursorBaseKeys: [String: String] = [
        "workout_sessions": "lastPull_workout_sessions",
        "session_exercises": "lastPull_session_exercises",
        "session_sets": "lastPull_session_sets",
        "session_set_tags": "lastPull_session_set_tags",
        "set_logs": "lastPull_set_logs",
        "routines": "lastPull_routines",
        "routine_exercises": "lastPull_routine_exercises",
        "routine_groups": "lastPull_routine_groups",
        "exercise_notes": "lastPull_exercise_notes",
        "user_settings": "lastPull_user_settings"
    ]

    init(modelContext: ModelContext, authStore: AuthStore, routineStore: RoutineStore, historyStore: HistoryStore, userId: String?, userKey: String) {
        self.modelContext = modelContext
        self.authStore = authStore
        self.routineStore = routineStore
        self.historyStore = historyStore
        self.userKey = userKey
        self.scopedUserId = userId
    }

    func configureNotesStore(_ store: ExerciseNotesStore?) {
        notesStore = store
    }

    private func cursorKey(for table: String) -> String {
        let base = cursorBaseKeys[table] ?? table
        return "sync_\(userKey)_\(base)"
    }

    // MARK: - Public entry points

    func enqueueSession(_ session: WorkoutSession) {
        guard let userId = authStore?.currentUserId else { return }
        guard let graph = buildSessionGraph(session: session, userId: userId) else { return }
        #if DEBUG
        print("[OUTBOX][ENQUEUE] session id=\(session.id) localId=\(session.id.uuidString) user=\(userId)")
        #endif
        if let data = try? isoEncoder.encode(graph), let payload = String(data: data, encoding: .utf8) {
            upsertOutbox(
                entity: .session,
                localId: session.id.uuidString,
                operation: "upsert",
                payload: payload
            )
        }
    }

    func enqueueRoutineSync() {
        guard let userId = authStore?.currentUserId, let store = routineStore else { return }
        let payload = buildRoutinePayload(store: store, userId: userId)
        if let data = try? isoEncoder.encode(payload), let payloadStr = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .routineAll, localId: "all_routines", operation: "upsert", payload: payloadStr)
        }
    }

    func enqueueRoutineDelete(routine: Routine) {
        guard let userId = authStore?.currentUserId else { return }
        let routineLocalId = routine.safeLocalId
        let routineUUID = UUID(uuidString: routineLocalId) ?? routine.id
        let deletedAt = Date()
        let row = RemoteRoutineRow(
            id: routineUUID,
            userId: userId,
            localId: routineLocalId,
            ownerUserId: userId,
            groupId: routine.groupId.isEmpty ? RoutineStore.defaultUserGroupId : routine.groupId,
            title: routine.name,
            isCoachSuggested: routine.isCoachSuggested,
            sortIndex: nil,
            payload: nil,
            deletedAt: deletedAt,
            createdAt: routine.createdAt,
            updatedAt: deletedAt
        )
        let exerciseRows: [RemoteRoutineExerciseRow] = routine.workouts.enumerated().map { idx, workout in
            RemoteRoutineExerciseRow(
                id: workout.id,
                userId: userId,
                routineId: routineUUID,
                routineLocalId: routineLocalId,
                localId: workout.id.uuidString,
                exerciseName: workout.name,
                sortOrder: idx,
                sortIndex: idx,
                deletedAt: deletedAt,
                createdAt: routine.createdAt,
                updatedAt: deletedAt
            )
        }
        let payload = RoutineDeletePayload(routine: row, routineExercises: exerciseRows)
        if let data = try? isoEncoder.encode(payload), let payloadStr = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .routineDelete, localId: routineLocalId, operation: "delete", payload: payloadStr)
        }
    }

    func enqueueSettingsSnapshot() {
        guard let userId = authStore?.currentUserId else { return }
        let settingsRow = currentUserSettingsRow(userId: userId)
        if let data = try? isoEncoder.encode(SettingsPayload(settings: settingsRow)), let payloadStr = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .settings, localId: userId.uuidString, operation: "upsert", payload: payloadStr)
        }
    }

    func enqueueFriendRequest(input: String) {
        guard let userId = authStore?.currentUserId else { return }
        let payload = ["input": input, "user_id": userId.uuidString]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
           let payloadStr = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .friendRequest, localId: UUID().uuidString, operation: "rpc", payload: payloadStr)
        }
    }

    func enqueueFriendAccept(requestId: UUID) {
        guard let userId = authStore?.currentUserId else { return }
        let payload = ["request_id": requestId.uuidString, "user_id": userId.uuidString]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
           let payloadStr = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .friendAccept, localId: requestId.uuidString, operation: "rpc", payload: payloadStr)
        }
    }

    func enqueueFriendRemove(friendId: UUID) {
        guard let userId = authStore?.currentUserId else { return }
        let payload = ["friend_id": friendId.uuidString, "user_id": userId.uuidString]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: []),
           let payloadStr = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .friendRemove, localId: friendId.uuidString, operation: "rpc", payload: payloadStr)
        }
    }

    func enqueueExerciseNote(_ note: ExerciseNote) {
        let normalizedKey = ExerciseKeyNormalizer.normalize(note.exerciseKey)
        let localKey = "\(note.userId.uuidString)::\(normalizedKey)"
        let row = RemoteExerciseNoteRow(
            id: note.id,
            userId: note.userId,
            localId: note.localId,
            exerciseKey: normalizedKey,
            displayName: note.displayName,
            noteText: note.noteText,
            createdAt: note.createdAt,
            updatedAt: note.updatedAt,
            deletedAt: note.deletedAt
        )
        #if DEBUG
        print("[NOTES][ENQUEUE] key=\(normalizedKey) user=\(note.userId) deleted=\(note.deletedAt != nil)")
        #endif
        if let data = try? isoEncoder.encode(row), let payload = String(data: data, encoding: .utf8) {
            upsertOutbox(entity: .exerciseNote, localId: localKey, operation: "upsert", payload: payload)
        }
    }

    func processOutboxAndPull() async {
        await runSync()
    }

    func syncNow() async {
        await runSync()
    }

    // MARK: - Flush with timeout

    func flush(reason: String, timeout: TimeInterval) async -> Bool {
        #if DEBUG
        debugPrintOutbox(label: "[SYNC][FLUSH] pre-flush \(reason)")
        #endif

        let finished = await runSyncWithTimeout(timeout: timeout)
        let pending = pendingOutboxCount()

        #if DEBUG
        debugPrintOutbox(label: "[SYNC][FLUSH] post-flush \(reason)")
        if finished == false {
            print("[SYNC][FLUSH] flush timed out after \(timeout) seconds")
        }
        if let error = latestOutboxError() {
            print("[SYNC][FLUSH] last outbox error: \(error)")
        }
        #endif

        return finished && pending == 0
    }

    // Back-compat wrappers
    func pushCompletedSessions(limit: Int = 10) async {
        guard let historyStore else { return }
        let sessions = historyStore.recentSessions(limit: limit)
        for session in sessions {
            enqueueSession(session)
        }
        await processOutboxOnly()
    }

    func upsertAllRoutines() async {
        enqueueRoutineSync()
        await processOutboxOnly()
    }

    func deleteRoutineRemote(routine: Routine) async {
        enqueueRoutineDelete(routine: routine)
        await processOutboxOnly()
    }

    // MARK: - Hydration from Server

    func hydrateFromServer(forceFull: Bool = false) async {
        #if DEBUG
        print("[SYNC][HYDRATE] hydrateFromServer called, forceFull: \(forceFull)")
        debugPrintCursors(label: "pre-pull")
        #endif

        if forceFull {
            #if DEBUG
            print("[SYNC][HYDRATE] forceFull: resetting all cursors for user")
            #endif
            // Reset all cursors for this user
            for table in cursorBaseKeys.keys {
                let key = cursorKey(for: table)
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        await pullAll()

        #if DEBUG
        debugPrintCursors(label: "post-pull")
        #endif
    }

    func hydrateOnLogin(userChanged: Bool = false) async {
        let localEmpty = await isLocalDataEmpty()
        let routinesEmpty = (routineStore?.routines.isEmpty ?? true)
        let forceFull = userChanged || routinesEmpty || localEmpty || !hasPulledBefore()
        #if DEBUG
        let uid = authStore?.currentUserId?.uuidString ?? "nil"
        let scope = AtlasPersistence.scope(for: uid)
        print("[SYNC][HYDRATE] hydrateOnLogin called user=\(uid) store=\(scope.storeURL.path) forceFull=\(forceFull) userChanged=\(userChanged) localEmpty=\(localEmpty) routinesEmpty=\(routinesEmpty)")
        #endif
        await hydrateFromServer(forceFull: forceFull)
        #if DEBUG
        debugPrintHydrationSummary(forceFull: forceFull)
        #endif
        await processOutboxOnly()
    }

    // MARK: - Local Data Checks

    func isLocalDataEmpty() async -> Bool {
        // Check if there are any ended sessions in SwiftData
        let sessionDescriptor = FetchDescriptor<WorkoutSession>()
        let sessionCount = (try? modelContext.fetchCount(sessionDescriptor)) ?? 0
        
        // Check if there are any routines in RoutineStore
        let routineCount = routineStore?.routines.count ?? 0

        #if DEBUG
        print("[SYNC][CHECK] local data check: sessions=\(sessionCount), routines=\(routineCount)")
        #endif

        return sessionCount == 0 && routineCount == 0
    }

    func hasPulledBefore() -> Bool {
        // Check if we have any cursor for workout_sessions (as a proxy for any pull)
        let key = cursorKey(for: "workout_sessions")
        return UserDefaults.standard.string(forKey: key) != nil
    }

    // MARK: - Core sync

    private func runSync() async {
        guard isSyncing == false else { return }
        guard let current = authStore?.currentUserId?.uuidString,
              AtlasPersistence.userHash(for: current) == userKey else { return }

        // Debounce frequent triggers before we flip state to hydrating.
        if let last = lastSyncTrigger, Date().timeIntervalSince(last) < 5 {
            return
        }
        lastSyncTrigger = Date()

        isSyncing = true
        syncState = .hydrating
        defer { isSyncing = false }

        // Check if we need a full hydration (first login or after wipe)
        let routinesEmpty = routineStore?.routines.isEmpty ?? true
        let shouldForceFull = await isLocalDataEmpty() || routinesEmpty || !hasPulledBefore()
        if shouldForceFull {
            #if DEBUG
            print("[SYNC][HYDRATE] runSync: forcing full hydration because local data is empty, routines missing, or never pulled before")
            #endif
            // Reset all cursors for this user
            for table in cursorBaseKeys.keys {
                let key = cursorKey(for: table)
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        await pullAll()
        seedOutboxFromLocal()
        enqueueSettingsSnapshot() // ensure latest prefs get pushed
        syncState = .pushing
        await processOutboxOnly()
        syncState = .ready
    }

    func processOutboxOnly() async {
        guard let current = authStore?.currentUserId?.uuidString,
              AtlasPersistence.userHash(for: current) == userKey else { return }
        guard let client = authStore?.supabaseClient else { return }
        
        #if DEBUG
        print("[SYNC][FLUSH] outbox flush start")
        #endif

        var totalSuccess = 0
        var totalFail = 0

        while true {
            var descriptor = FetchDescriptor<SyncOutboxItem>(
                sortBy: [
                    SortDescriptor(\.createdAt, order: .forward)
                ]
            )
            descriptor.fetchLimit = 50
            let items = (try? modelContext.fetch(descriptor)) ?? []

            #if DEBUG
            print("[SYNC][FLUSH] batch count: \(items.count)")
            #endif

            var processedAny = false
            for item in items {
                if let next = item.nextAttemptAt, next > Date() {
                    continue
                }
                let success = await processOutboxItem(item, client: client)
                processedAny = true
                if success {
                    modelContext.delete(item)
                    totalSuccess += 1
                } else {
                    item.retryCount += 1
                    let backoffSeconds = min(300, pow(2.0, Double(item.retryCount)))
                    item.nextAttemptAt = Date().addingTimeInterval(backoffSeconds)
                    totalFail += 1
                    #if DEBUG
                    print("[SYNC][FLUSH] outbox item failed: \(item.entityType) \(item.entityLocalId), error: \(item.lastError ?? "unknown")")
                    #endif
                }
                try? modelContext.save()
            }

            if processedAny == false || items.isEmpty {
                break
            }
        }

        #if DEBUG
        print("[SYNC][FLUSH] outbox flush end: success=\(totalSuccess), fail=\(totalFail)")
        #endif
    }

    private func processOutboxItem(_ item: SyncOutboxItem, client: SupabaseClient) async -> Bool {
        do {
            let entity = OutboxEntity(rawValue: item.entityType) ?? .session
            switch entity {
            case .session:
                guard let data = item.payloadJSON.data(using: .utf8) else { return true }
                let graph = try isoDecoder.decode(SessionGraphPayload.self, from: data)
                try await pushSessionGraph(graph, client: client)
            case .routineAll:
                guard let data = item.payloadJSON.data(using: .utf8) else { return true }
                let payload = try isoDecoder.decode(RoutineSyncPayload.self, from: data)
                try await pushRoutines(payload, client: client)
            case .routineDelete:
                guard let data = item.payloadJSON.data(using: .utf8) else { return true }
                if let payload = try? isoDecoder.decode(RoutineDeletePayload.self, from: data) {
                    try await client.from("routines")
                        .upsert(payload.routine, onConflict: "owner_user_id,local_id", returning: .minimal)
                        .execute()
                    if payload.routineExercises.isEmpty == false {
                        try await client.from("routine_exercises")
                            .upsert(payload.routineExercises, onConflict: "user_id,local_id", returning: .minimal)
                            .execute()
                    }
                } else {
                    let row = try isoDecoder.decode(RemoteRoutineRow.self, from: data)
                    try await client.from("routines")
                        .upsert(row, onConflict: "owner_user_id,local_id", returning: .minimal)
                        .execute()
                }
            case .settings:
                guard let data = item.payloadJSON.data(using: .utf8) else { return true }
                let payload = try isoDecoder.decode(SettingsPayload.self, from: data)
                try await client.from("user_settings")
                    .upsert(payload.settings, onConflict: "user_id", returning: .minimal)
                    .execute()
            case .friendRequest:
                guard let dict = try JSONSerialization.jsonObject(with: Data(item.payloadJSON.utf8)) as? [String: Any],
                      let input = dict["input"] as? String else { return true }
                if input.contains("@") {
                    _ = try await client.rpc("send_friend_request", params: ["to_email": input]).execute()
                } else {
                    _ = try await client.rpc("send_friend_request_to_username", params: ["to_username": input]).execute()
                }
            case .friendAccept:
                guard let dict = try JSONSerialization.jsonObject(with: Data(item.payloadJSON.utf8)) as? [String: Any],
                      let requestId = dict["request_id"] as? String else { return true }
                _ = try await client.rpc("respond_friend_request", params: ["request_id": requestId, "decision": "accepted"]).execute()
            case .friendRemove:
                guard let dict = try JSONSerialization.jsonObject(with: Data(item.payloadJSON.utf8)) as? [String: Any],
                      let friendId = dict["friend_id"] as? String else { return true }
                _ = try await client.rpc("remove_friend", params: ["friend_id": friendId]).execute()
            case .exerciseNote:
                guard let data = item.payloadJSON.data(using: .utf8) else { return true }
                let row = try isoDecoder.decode(RemoteExerciseNoteRow.self, from: data)
                guard let currentUser = authStore?.currentUserId, currentUser == row.userId else {
                    item.lastError = "user mismatch; skip"
                    return true
                }
                do {
                    try await client.from("exercise_notes")
                        .upsert(row, onConflict: "user_id,exercise_key", returning: .minimal)
                        .execute()
                    #if DEBUG
                    print("[NOTES][PUSH] success key=\(row.exerciseKey) user=\(row.userId)")
                    #endif
                } catch {
                    #if DEBUG
                    print("[NOTES][PUSH] fail key=\(row.exerciseKey) error=\(error.localizedDescription)")
                    #endif
                    if isMissingExerciseNotesTable(error) {
                        item.lastError = error.localizedDescription
                        return false
                    }
                    throw error
                }
            }
            return true
        } catch {
            item.lastError = error.localizedDescription
            if isUnauthorized(error), await refreshSession() {
                return await processOutboxItem(item, client: client)
            }
            return false
        }
    }

    private func pushSessionGraph(_ graph: SessionGraphPayload, client: SupabaseClient) async throws {
        #if DEBUG
        let tagCount = graph.sets.filter { ($0.tag?.isEmpty == false) }.count
        let warmupCount = graph.sets.filter { $0.tag == "W" }.count
        print("[SYNC][PUSH] sessions=1 exercises=\(graph.exercises.count) sets=\(graph.sets.count) warmups=\(warmupCount) tags=\(tagCount) set_logs=\(graph.sets.count)")
        #endif
        try await client.from("workout_sessions")
            .upsert(graph.session, onConflict: "id", returning: .minimal)
            .execute()
        if !graph.exercises.isEmpty {
            try await client.from("session_exercises")
                .upsert(graph.exercises, onConflict: "id", returning: .minimal)
                .execute()
        }
        if !graph.sets.isEmpty {
            try await client.from("set_logs")
                .upsert(graph.sets, onConflict: "id", returning: .minimal)
                .execute()

            let sessionSetRows = graph.sets.map { set in
                let setLocalId = (set.localId?.isEmpty == false) ? set.localId! : set.id.uuidString
                return RemoteSessionSetRow(
                    id: set.id,
                    sessionId: graph.session.id,
                    exerciseId: set.sessionExerciseId,
                    userId: set.userId,
                    localId: setLocalId,
                    weightKg: set.weightKg,
                    reps: set.reps,
                    isWarmup: set.tag == "W",
                    isBodyweight: (set.tag?.lowercased() == "bw") || (set.enteredUnit?.lowercased() == "bw"),
                    weightUnit: set.enteredUnit ?? "kg",
                    enteredUnit: set.enteredUnit,
                    enteredWeight: set.enteredWeight,
                    createdAt: set.createdAt,
                    updatedAt: set.updatedAt ?? set.createdAt,
                    deletedAt: nil
                )
            }
            try await client.from("session_sets")
                .upsert(sessionSetRows, onConflict: "id", returning: .minimal)
                .execute()

            let tagRows = graph.sets.compactMap { set -> RemoteSessionSetTagRow? in
                guard let tag = set.tag else { return nil }
                return RemoteSessionSetTagRow(
                    id: UUID(),
                    setId: set.id,
                    userId: set.userId,
                    tag: tag,
                    createdAt: set.createdAt,
                    updatedAt: set.updatedAt,
                    deletedAt: set.deletedAt
                )
            }
            if !tagRows.isEmpty {
                try await client.from("session_set_tags")
                    .upsert(tagRows, onConflict: "set_id,tag", returning: .minimal)
                    .execute()
            }
        }
    }

    private func pushRoutines(_ payload: RoutineSyncPayload, client: SupabaseClient) async throws {
        #if DEBUG
        let user = payload.routines.first?.ownerUserId ?? payload.routines.first?.userId ?? authStore?.currentUserId
        let scope = AtlasPersistence.scope(for: user?.uuidString)
        print("[ROUTINES][PUSH] routines=\(payload.routines.count) routine_exercises=\(payload.routineExercises.count) groups=\(payload.routineGroups.count) user=\(user?.uuidString ?? "nil") store=\(scope.storeURL.path)")
        #endif
        if !payload.routines.isEmpty {
            try await client.from("routines")
                .upsert(payload.routines, onConflict: "owner_user_id,local_id", returning: .minimal)
                .execute()
        }
        if !payload.routineExercises.isEmpty {
            try await client.from("routine_exercises")
                .upsert(payload.routineExercises, onConflict: "user_id,local_id", returning: .minimal)
                .execute()
        }
        if !payload.routineGroups.isEmpty {
            try await client.from("routine_groups")
                .upsert(payload.routineGroups, onConflict: "user_id,group_id", returning: .minimal)
                .execute()
        }
    }

    // MARK: - Pull & merge

    private func pullAll() async {
        guard let client = authStore?.supabaseClient, let userId = authStore?.currentUserId else { return }

        var pulledSessions = 0
        var pulledExercises = 0
        var pulledSets = 0
        var pulledTags = 0
        var pulledSessionSets = 0
        var pulledSetTags = 0
        var pulledRoutines = 0
        var pulledRoutineExercises = 0
        var pulledExerciseNotes = 0

        #if DEBUG
        print("[SYNC][HYDRATE] hydration pull start")
        #endif

        await pullTable("workout_sessions", client: client, map: { [weak self] (rows: [RemoteSessionRow]) in
            #if DEBUG
            print("[SYNC][HYDRATE] fetched \(rows.count) workout_sessions")
            #endif
            pulledSessions += rows.count
            await self?.mergeSessions(rows)
        }, filter: ("user_id", userId.uuidString))

        await pullTable("session_exercises", client: client, map: { [weak self] (rows: [RemoteExerciseRow]) in
            #if DEBUG
            print("[SYNC][HYDRATE] fetched \(rows.count) session_exercises")
            #endif
            pulledExercises += rows.count
            await self?.mergeExercises(rows)
        }, filter: ("user_id", userId.uuidString))

        await pullTable("set_logs", client: client, map: { [weak self] (rows: [RemoteSetRow]) in
            #if DEBUG
            print("[SYNC][HYDRATE] fetched \(rows.count) set_logs")
            #endif
            pulledSets += rows.count
            pulledTags += rows.filter { $0.tag != nil }.count
            await self?.mergeSets(rows)
        }, filter: ("user_id", userId.uuidString))

        let sessionSetResult = await pullSessionSets(client: client, userId: userId)
        pulledSessionSets = sessionSetResult.0
        pulledSetTags = sessionSetResult.1
        pulledSets += sessionSetResult.0

        await pullTable("routines", client: client, map: { [weak self] (rows: [RemoteRoutineRow]) in
            pulledRoutines += rows.count
            #if DEBUG
            let exerciseCount = rows.reduce(0) { $0 + ($1.payload?.workouts.count ?? 0) }
            print("[ROUTINE][PULL] fetched routines count=\(rows.count) exercises=\(exerciseCount)")
            #endif
            await self?.mergeRoutines(rows, userId: userId)
        }, filter: nil, orFilter: "owner_user_id.eq.\(userId.uuidString),user_id.eq.\(userId.uuidString)")

        await pullTable("routine_exercises", client: client, map: { [weak self] (rows: [RemoteRoutineExerciseRow]) in
            #if DEBUG
            print("[ROUTINE][PULL] fetched routine_exercises count=\(rows.count)")
            #endif
            pulledRoutineExercises += rows.count
            await self?.mergeRoutineExercises(rows)
        }, filter: nil, orFilter: "user_id.eq.\(userId.uuidString)")

        await pullTable("routine_groups", client: client, map: { [weak self] (rows: [RemoteRoutineGroupRow]) in
            #if DEBUG
            print("[SYNC][HYDRATE] fetched \(rows.count) routine_groups")
            #endif
            await self?.mergeRoutineGroups(rows, userId: userId)
        }, filter: ("user_id", userId.uuidString), orFilter: "user_id.eq.\(userId.uuidString)")

        pulledExerciseNotes = await pullExerciseNotes(client: client, userId: userId)

        await pullTable("user_settings", client: client, map: { [weak self] (rows: [RemoteUserSettingsRow]) in
            #if DEBUG
            print("[SYNC][HYDRATE] fetched \(rows.count) user_settings")
            #endif
            self?.mergeSettings(rows)
        }, filter: ("user_id", userId.uuidString))

        let endedSessionCount = (try? modelContext.fetch(FetchDescriptor<WorkoutSession>()))?
            .filter { $0.endedAt != nil && $0.totalSets > 0 && $0.deletedAt == nil && $0.isHidden == false }.count ?? 0

        #if DEBUG
        let sessionCount = (try? modelContext.fetchCount(FetchDescriptor<WorkoutSession>())) ?? 0
        let exerciseCount = (try? modelContext.fetchCount(FetchDescriptor<ExerciseLog>())) ?? 0
        let setCount = (try? modelContext.fetchCount(FetchDescriptor<SetLog>())) ?? 0
        let routineCount = routineStore?.routines.count ?? 0
        let scope = AtlasPersistence.scope(for: userId.uuidString)
        let totalTags = pulledTags + pulledSetTags
        print("[SYNC][PULL] sessions=\(pulledSessions) exercises=\(pulledExercises) sets=\(pulledSets) tags=\(totalTags) routines=\(pulledRoutines) routine_exercises=\(pulledRoutineExercises) notes=\(pulledExerciseNotes) user=\(userId) store=\(scope.storeURL.path)")
        print("[SYNC][HYDRATE] pull counts sessions=\(sessionCount) exercises=\(exerciseCount) sets=\(setCount) routines=\(routineCount)")
        print("[ROUTINES][PULL] routines=\(pulledRoutines) routine_exercises=\(pulledRoutineExercises) user=\(userId.uuidString)")
        #endif

        if !didRetryGraphPull {
            let sessionCount = (try? modelContext.fetchCount(FetchDescriptor<WorkoutSession>())) ?? 0
            let setCount = (try? modelContext.fetchCount(FetchDescriptor<SetLog>())) ?? 0
            if sessionCount > 0 && setCount == 0 && endedSessionCount > 0 {
                #if DEBUG
                print("[SYNC][HYDRATE][WARN] sessions present but no sets; forcing one-time graph re-pull")
                #endif
                didRetryGraphPull = true
                let resetTables = ["session_exercises", "set_logs", "session_sets", "session_set_tags"]
                resetTables.forEach { table in
                    UserDefaults.standard.removeObject(forKey: cursorKey(for: table))
                }
                await pullTable("session_exercises", client: client, map: { [weak self] (rows: [RemoteExerciseRow]) in
                    await self?.mergeExercises(rows)
                }, filter: ("user_id", userId.uuidString), forceResetCursor: true)

                await pullTable("set_logs", client: client, map: { [weak self] (rows: [RemoteSetRow]) in
                    await self?.mergeSets(rows)
                }, filter: ("user_id", userId.uuidString), forceResetCursor: true)

                let retrySessionSets = await pullSessionSets(client: client, userId: userId, forceFull: true)
                pulledSessionSets += retrySessionSets.0
                pulledSetTags += retrySessionSets.1
                pulledSets += retrySessionSets.0
                #if DEBUG
                let retrySetCount = (try? modelContext.fetchCount(FetchDescriptor<SetLog>())) ?? 0
                print("[SYNC][HYDRATE][RETRY] completed graph re-pull; setCount=\(retrySetCount)")
                #endif
            }
        }

        await backfillSessionDetailTextIfNeeded()

        // Notify HistoryStore observers that data may have changed after hydration
        await MainActor.run {
            historyStore?.notifyDataChanged()
        }

        #if DEBUG
        print("[SYNC][HYDRATE] hydration pull end")
        #endif
    }

    func deleteRemoteSession(sessionId: UUID) async -> (Bool, String?) {
        guard let client = authStore?.supabaseClient else {
            #if DEBUG
            print("[SYNC][DELETE] no client, cannot delete session=\(sessionId)")
            #endif
            return (false, "Not signed in.")
        }
        do {
            #if DEBUG
            print("[SYNC][DELETE] calling RPC delete_workout_session_graph session=\(sessionId)")
            #endif
            let response = try await client.rpc("delete_workout_session_graph", params: ["session_uuid": sessionId.uuidString]).execute()
            #if DEBUG
            if let responseData = String(data: response.data, encoding: .utf8) {
                print("[SYNC][DELETE] RPC success session=\(sessionId) response=\(responseData)")
            }
            #endif
            return (true, nil)
        } catch {
            #if DEBUG
            print("[SYNC][DELETE] RPC failed session=\(sessionId) error=\(error.localizedDescription)")
            #endif
            return (false, error.localizedDescription)
        }
    }

    private func pullSessionSets(client: SupabaseClient, userId: UUID, forceFull: Bool = false) async -> (Int, Int) {
        let (tagMap, tagCount) = await pullSessionSetTags(client: client, userId: userId, forceFull: forceFull)
        var useUpdatedAt = true
        let key = cursorKey(for: "session_sets")
        if forceFull { UserDefaults.standard.removeObject(forKey: key) }
        var cursor = UserDefaults.standard.string(forKey: key)
        var maxUpdated: Date?
        var totalFetched = 0

        while true {
            var query = client.from("session_sets").select()
                .eq("user_id", value: userId.uuidString)
            if let cursor {
                let column = useUpdatedAt ? "updated_at" : "created_at"
                query = query.gt(column, value: cursor)
            }
            let column = useUpdatedAt ? "updated_at" : "created_at"
            let ordered = query.order(column, ascending: true).limit(200)
            do {
                let rows: [RemoteSessionSetRow] = try await ordered.execute().value
                if rows.isEmpty { break }
                #if DEBUG
                print("[SYNC][HYDRATE] fetched \(rows.count) session_sets (useUpdatedAt=\(useUpdatedAt))")
                #endif
                totalFetched += rows.count
                await mergeSessionSets(rows, tagMap: tagMap)
                if let last = rows.compactMap({ useUpdatedAt ? ($0.updatedAt ?? $0.createdAt) : $0.createdAt }).max() {
                    maxUpdated = last
                    cursor = isoFormatter.string(from: last)
                }
                if rows.count < 200 { break }
            } catch {
                if useUpdatedAt, let postError = error as? PostgrestError,
                   postError.message.lowercased().contains("updated_at") {
                    #if DEBUG
                    print("[SYNC][HYDRATE] session_sets fallback to created_at ordering")
                    #endif
                    useUpdatedAt = false
                    cursor = nil
                    continue
                }
                #if DEBUG
                print("[SYNC][HYDRATE] session_sets fetch failed: \(error)")
                #endif
                break
            }
        }

        if let maxUpdated {
            UserDefaults.standard.set(isoFormatter.string(from: maxUpdated), forKey: key)
            #if DEBUG
            print("[SYNC][HYDRATE] fetched session_sets totalUpdatedThrough=\(isoFormatter.string(from: maxUpdated)) tags=\(tagCount)")
            #endif
        }
        return (totalFetched, tagCount)
    }

    private func pullExerciseNotes(client: SupabaseClient, userId: UUID) async -> Int {
        let key = cursorKey(for: "exercise_notes")
        var cursor = UserDefaults.standard.string(forKey: key)
        var maxUpdated: Date?
        var totalFetched = 0

        while true {
            var query = client.from("exercise_notes").select()
                .eq("user_id", value: userId.uuidString)
            if let cursor {
                query = query.gt("updated_at", value: cursor)
            }
            let ordered = query.order("updated_at", ascending: true).limit(200)
            do {
                let rows: [RemoteExerciseNoteRow] = try await ordered.execute().value
                if rows.isEmpty { break }
                totalFetched += rows.count
                await mergeExerciseNotes(rows)
                if let last = rows.compactMap({ $0.updatedAt }).max() {
                    maxUpdated = last
                    cursor = isoFormatter.string(from: last)
                }
                if rows.count < 200 { break }
            } catch {
                if isMissingExerciseNotesTable(error) {
                    #if DEBUG
                    print("[NOTES][PULL][SKIP] remote table missing, local-only mode")
                    #endif
                    break
                }
                #if DEBUG
                print("[NOTES][PULL][ERROR] \(error.localizedDescription)")
                #endif
                break
            }
        }

        if let maxUpdated {
            UserDefaults.standard.set(isoFormatter.string(from: maxUpdated), forKey: key)
        }
        return totalFetched
    }

    private func pullSessionSetTags(client: SupabaseClient, userId: UUID, forceFull: Bool = false) async -> ([UUID: String], Int) {
        var tags: [UUID: String] = [:]
        var totalFetched = 0
        var useUpdatedAt = true
        let key = cursorKey(for: "session_set_tags")
        if forceFull { UserDefaults.standard.removeObject(forKey: key) }
        var cursor = UserDefaults.standard.string(forKey: key)
        var maxDate: Date?

        while true {
            var query = client.from("session_set_tags").select()
                .eq("user_id", value: userId.uuidString)
            if let cursor {
                let column = useUpdatedAt ? "updated_at" : "created_at"
                query = query.gt(column, value: cursor)
            }
            let column = useUpdatedAt ? "updated_at" : "created_at"
            let ordered = query.order(column, ascending: true).limit(200)
            do {
                let rows: [RemoteSessionSetTagRow] = try await ordered.execute().value
                if rows.isEmpty { break }
                totalFetched += rows.count
                for row in rows {
                    tags[row.setId] = row.tag
                }
                if let last = rows.compactMap({ useUpdatedAt ? ($0.updatedAt ?? $0.createdAt) : $0.createdAt }).max() {
                    maxDate = last
                    cursor = isoFormatter.string(from: last)
                }
                if rows.count < 200 { break }
            } catch {
                if useUpdatedAt, let postError = error as? PostgrestError,
                   postError.message.lowercased().contains("updated_at") {
                    #if DEBUG
                    print("[SYNC][HYDRATE] session_set_tags fallback to created_at ordering")
                    #endif
                    useUpdatedAt = false
                    cursor = nil
                    continue
                }
                #if DEBUG
                print("[SYNC][HYDRATE] session_set_tags fetch failed: \(error)")
                #endif
                break
            }
        }

        if let maxDate {
            UserDefaults.standard.set(isoFormatter.string(from: maxDate), forKey: key)
        }

        return (tags, totalFetched)
    }

    private func seedOutboxFromLocal() {
        guard let historyStore else { return }
        let sessions = historyStore.recentSessions(limit: 50)
        for session in sessions where session.totalSets > 0 && session.endedAt != nil {
            enqueueSession(session)
        }
        enqueueRoutineSync()
    }

    private func pullTable<T: Decodable>(
        _ table: String,
        client: SupabaseClient,
        map: @escaping ([T]) async -> Void,
        filter: (String, String)? = nil,
        orFilter: String? = nil,
        forceResetCursor: Bool = false,
        useUpdatedAt: Bool = true
    ) async {
        let key = cursorKey(for: table)
        if forceResetCursor {
            UserDefaults.standard.removeObject(forKey: key)
        }
        var cursor = UserDefaults.standard.string(forKey: key)
        var maxUpdated: Date?

        while true {
            var query = client.from(table).select()
            if let filter {
                query = query.eq(filter.0, value: filter.1)
            }
            if let orFilter {
                query = query.or(orFilter)
            }
            if let cursor {
                let column = useUpdatedAt ? "updated_at" : "created_at"
                query = query.gt(column, value: cursor)
            }
            let column = useUpdatedAt ? "updated_at" : "created_at"
            let ordered = query.order(column, ascending: true).limit(200)
            do {
                let rows: [T] = try await ordered.execute().value
                if rows.isEmpty { break }
                await map(rows)
                let maxDate: Date?
                if useUpdatedAt {
                    maxDate = extractMaxUpdated(rows: rows)
                } else {
                    maxDate = extractMaxCreated(rows: rows)
                }
                if let last = maxDate {
                    maxUpdated = last
                    cursor = isoFormatter.string(from: last)
                }
                if rows.count < 200 { break }
            } catch {
                // Fallback when updated_at missing (42703) by retrying with created_at
                if useUpdatedAt, let postError = error as? PostgrestError,
                   postError.message.lowercased().contains("updated_at") {
                    await pullTable(table, client: client, map: map, filter: filter, orFilter: orFilter, forceResetCursor: true, useUpdatedAt: false)
                }
                break
            }
        }

        if let maxUpdated {
            UserDefaults.standard.set(isoFormatter.string(from: maxUpdated), forKey: key)
        }
    }

    private func extractMaxUpdated<T>(rows: [T]) -> Date? {
        switch rows.first {
        case is RemoteSessionRow:
            return (rows as? [RemoteSessionRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteExerciseRow:
            return (rows as? [RemoteExerciseRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteSetRow:
            return (rows as? [RemoteSetRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteRoutineRow:
            return (rows as? [RemoteRoutineRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteRoutineExerciseRow:
            return (rows as? [RemoteRoutineExerciseRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteRoutineGroupRow:
            return (rows as? [RemoteRoutineGroupRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteUserSettingsRow:
            return (rows as? [RemoteUserSettingsRow])?.compactMap { $0.updatedAt }.max()
        case is RemoteExerciseNoteRow:
            return (rows as? [RemoteExerciseNoteRow])?.compactMap { $0.updatedAt }.max()
        default:
            return nil
        }
    }

    private func extractMaxCreated<T>(rows: [T]) -> Date? {
        switch rows.first {
        case is RemoteSessionRow:
            return (rows as? [RemoteSessionRow])?.compactMap { $0.createdAt }.max()
        case is RemoteExerciseRow:
            return (rows as? [RemoteExerciseRow])?.compactMap { $0.createdAt }.max()
        case is RemoteSetRow:
            return (rows as? [RemoteSetRow])?.compactMap { $0.createdAt }.max()
        case is RemoteSessionSetRow:
            return (rows as? [RemoteSessionSetRow])?.compactMap { $0.createdAt }.max()
        case is RemoteRoutineRow:
            return (rows as? [RemoteRoutineRow])?.compactMap { $0.createdAt }.max()
        case is RemoteRoutineExerciseRow:
            return (rows as? [RemoteRoutineExerciseRow])?.compactMap { $0.createdAt }.max()
        case is RemoteRoutineGroupRow:
            return (rows as? [RemoteRoutineGroupRow])?.compactMap { $0.createdAt }.max()
        case is RemoteUserSettingsRow:
            return (rows as? [RemoteUserSettingsRow])?.compactMap { $0.createdAt }.max()
        case is RemoteExerciseNoteRow:
            return (rows as? [RemoteExerciseNoteRow])?.compactMap { $0.createdAt }.max()
        default:
            return nil
        }
    }

    // MARK: - Merge helpers

    private func mergeSessions(_ rows: [RemoteSessionRow]) async {
        let existing = (try? modelContext.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        var existingMap: [UUID: WorkoutSession] = [:]
        existing.forEach { existingMap[$0.id] = $0 }

        for row in rows {
            if let local = existingMap[row.id] {
                if row.updatedAt > local.updatedAt {
                    local.routineId = row.routineLocalId.flatMap(UUID.init(uuidString:))
                    local.routineTemplateId = row.routineLocalId.flatMap(UUID.init(uuidString:))
                    local.routineTitle = row.routineTitle
                    local.weightUnitRaw = (row.weightUnit ?? local.weightUnitRaw).lowercased()
                    local.displayUnitRaw = (row.displayUnit ?? row.weightUnit ?? local.displayUnitRaw).lowercased()
                    local.volumeValue = row.volumeValue ?? local.volumeValue
                    local.startedAt = row.startedAt ?? local.startedAt
                    local.endedAt = row.endedAt
                    local.totalSets = row.totalSets
                    local.totalReps = row.totalReps
                    local.volumeKg = row.totalVolumeKg
                    local.detailText = row.detailText ?? local.detailText
                    local.updatedAt = row.updatedAt
                    local.deletedAt = row.deletedAt
                    if row.deletedAt != nil {
                        local.isHidden = true
                    }
                }
            } else {
                let session = WorkoutSession(
                    id: row.id,
                    routineId: row.routineLocalId.flatMap(UUID.init(uuidString:)),
                    routineTemplateId: row.routineLocalId.flatMap(UUID.init(uuidString:)),
                    routineTitle: row.routineTitle,
                    weightUnit: WorkoutUnits(from: row.weightUnit ?? "kg"),
                    displayUnit: WorkoutUnits(from: row.displayUnit ?? row.weightUnit ?? "kg"),
                    volumeValue: row.volumeValue,
                    startedAt: row.startedAt ?? Date(),
                    endedAt: row.endedAt,
                    totalSets: row.totalSets,
                    totalReps: row.totalReps,
                    volumeKg: row.totalVolumeKg,
                    aiPostSummaryText: "",
                    aiPostSummaryJSON: "",
                    rating: nil,
                    isCompleted: row.endedAt != nil,
                    isHidden: row.deletedAt != nil,
                    durationSeconds: row.endedAt != nil && row.startedAt != nil ? Int(row.endedAt!.timeIntervalSince(row.startedAt!)) : nil,
                    aiPostSummaryGeneratedAt: nil,
                    aiPostSummaryModel: nil,
                    detailText: row.detailText,
                    updatedAt: row.updatedAt,
                    deletedAt: row.deletedAt,
                    exercises: []
                )
                modelContext.insert(session)
                existingMap[session.id] = session
            }
        }
        try? modelContext.save()
    }

    private func mergeExercises(_ rows: [RemoteExerciseRow]) async {
        let sessions = (try? modelContext.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let exercises = (try? modelContext.fetch(FetchDescriptor<ExerciseLog>())) ?? []
        var map: [UUID: ExerciseLog] = [:]
        exercises.forEach { map[$0.id] = $0 }
        let sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        for row in rows {
            guard let session = sessionMap[row.sessionId] else { continue }
            if let local = map[row.id] {
                if row.updatedAt > local.updatedAt {
                    local.name = row.exerciseName
                    local.orderIndex = row.sortOrder
                    local.session = session
                    local.updatedAt = row.updatedAt
                    local.deletedAt = row.deletedAt
                }
            } else {
                let log = ExerciseLog(
                    id: row.id,
                    name: row.exerciseName,
                    orderIndex: row.sortOrder,
                    session: session,
                    updatedAt: row.updatedAt,
                    deletedAt: row.deletedAt,
                    sets: []
                )
                session.exercises.append(log)
                map[log.id] = log
            }
        }
        try? modelContext.save()
    }

    private func mergeSets(_ rows: [RemoteSetRow]) async {
        let exercises = (try? modelContext.fetch(FetchDescriptor<ExerciseLog>())) ?? []
        let sets = (try? modelContext.fetch(FetchDescriptor<SetLog>())) ?? []
        var setMap: [UUID: SetLog] = [:]
        sets.forEach { setMap[$0.id] = $0 }
        let exMap = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })

        for row in rows {
            guard let exercise = exMap[row.sessionExerciseId] else { continue }
            if let local = setMap[row.id] {
                if row.updatedAt > local.updatedAt {
                    local.weightKg = row.weightKg
                    local.reps = row.reps
                    local.tagRaw = row.tag ?? local.tagRaw
                    local.enteredUnitRaw = row.enteredUnit ?? local.enteredUnitRaw
                    local.enteredWeight = row.enteredWeight ?? local.enteredWeight
                    local.createdAt = row.performedAt
                    local.updatedAt = row.updatedAt
                    local.deletedAt = row.deletedAt
                }
            } else {
                let set = SetLog(
                    id: row.id,
                    tag: row.tag ?? "S",
                    weightKg: row.weightKg,
                    reps: row.reps,
                    enteredUnit: WorkoutUnits(from: row.enteredUnit ?? "kg"),
                    enteredWeight: row.enteredWeight,
                    createdAt: row.performedAt,
                    updatedAt: row.updatedAt,
                    exercise: exercise
                )
                set.deletedAt = row.deletedAt
                exercise.sets.append(set)
                setMap[set.id] = set
            }
        }
        try? modelContext.save()
    }

    private func mergeSessionSets(_ rows: [RemoteSessionSetRow], tagMap: [UUID: String]) async {
        guard rows.isEmpty == false else { return }
        let converted: [RemoteSetRow] = rows.map { row in
            let tag = tagMap[row.id] ?? (row.isWarmup == true ? "W" : nil)
            return RemoteSetRow(
                id: row.id,
                sessionExerciseId: row.exerciseId,
                userId: row.userId,
                localId: row.localId,
                performedAt: row.createdAt,
                weightKg: row.weightKg,
                reps: row.reps,
                weightUnit: row.weightUnit ?? row.enteredUnit ?? "kg",
                enteredUnit: row.enteredUnit ?? "kg",
                enteredWeight: row.enteredWeight,
                tag: tag,
                createdAt: row.createdAt,
                updatedAt: row.updatedAt ?? row.createdAt,
                deletedAt: row.deletedAt
            )
        }
        await mergeSets(converted)
    }

    private func mergeRoutines(_ rows: [RemoteRoutineRow], userId: UUID) async {
        guard let store = routineStore else { return }
        store.mergeRemoteRoutines(rows: rows, userId: userId)
    }

    private func mergeRoutineExercises(_ rows: [RemoteRoutineExerciseRow]) async {
        routineStore?.mergeRemoteRoutineExercises(rows: rows)
    }

    private func mergeRoutineGroups(_ rows: [RemoteRoutineGroupRow], userId: UUID) async {
        routineStore?.mergeRemoteRoutineGroups(rows: rows, userId: userId)
    }

    private func mergeExerciseNotes(_ rows: [RemoteExerciseNoteRow]) async {
        let existing = (try? modelContext.fetch(FetchDescriptor<ExerciseNote>())) ?? []
        var mapByKey: [UUID: [String: ExerciseNote]] = [:]
        var mapByLocalId: [UUID: [String: ExerciseNote]] = [:]
        for note in existing {
            var bucket = mapByKey[note.userId] ?? [:]
            bucket[note.exerciseKey] = note
            mapByKey[note.userId] = bucket
            var localBucket = mapByLocalId[note.userId] ?? [:]
            localBucket[note.localId] = note
            mapByLocalId[note.userId] = localBucket
        }

        var merged = 0
        for row in rows {
            let key = ExerciseKeyNormalizer.normalize(row.exerciseKey)
            var bucket = mapByKey[row.userId] ?? [:]
            var localBucket = mapByLocalId[row.userId] ?? [:]
            let local: ExerciseNote? = bucket[key] ?? localBucket[row.localId ?? ""]
            if let local {
                if row.updatedAt > local.updatedAt {
                    local.exerciseKey = key
                    local.displayName = row.displayName
                    local.noteText = row.noteText
                    local.localId = row.localId ?? local.localId
                    local.deletedAt = row.deletedAt
                    local.createdAt = row.createdAt
                    local.updatedAt = row.updatedAt
                    merged += 1
                }
            } else {
                let note = ExerciseNote(
                    id: row.id,
                    userId: row.userId,
                    localId: row.localId ?? row.id.uuidString,
                    exerciseKey: key,
                    displayName: row.displayName,
                    noteText: row.noteText,
                    createdAt: row.createdAt,
                    updatedAt: row.updatedAt,
                    deletedAt: row.deletedAt
                )
                modelContext.insert(note)
                bucket[key] = note
                if let lid = row.localId {
                    localBucket[lid] = note
                }
                merged += 1
            }
            mapByKey[row.userId] = bucket
            mapByLocalId[row.userId] = localBucket
        }

        try? modelContext.save()
        notesStore?.notifyChange()
        #if DEBUG
        print("[NOTES][PULL] rows=\(rows.count) merged=\(merged) user=\(authStore?.currentUserId?.uuidString ?? "nil")")
        #endif
    }

    private func mergeSettings(_ rows: [RemoteUserSettingsRow]) {
        guard let row = rows.first else { return }
        let defaults = UserDefaults.standard
        let localUpdated = defaults.object(forKey: "user_settings.updated_at") as? Date ?? .distantPast
        guard row.updatedAt >= localUpdated else { return }
        if let weight = row.weightUnit { defaults.set(weight, forKey: "weightUnit") }
        if let pinned = row.pinnedExercises, let data = try? JSONEncoder().encode(pinned), let string = String(data: data, encoding: .utf8) {
            defaults.set(string, forKey: "pinned_exercise_ids")
        }
        if let v = row.statsShowMinimums { defaults.set(v, forKey: "statsShowMinimums") }
        if let v = row.statsShowMuscles { defaults.set(v, forKey: "statsShowMuscles") }
        if let v = row.statsShowSections { defaults.set(v, forKey: "statsShowSections") }
        if let v = row.statsShowAlerts { defaults.set(v, forKey: "statsShowAlerts") }
        defaults.set(row.updatedAt, forKey: "user_settings.updated_at")
    }

    private func backfillSessionDetailTextIfNeeded() async {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? .distantPast
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 120
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        let candidates = sessions
            .filter { session in
                guard session.deletedAt == nil else { return false }
                guard session.isHidden == false else { return false }
                guard session.totalSets > 0 else { return false }
                guard let ended = session.endedAt else { return false }
                guard ended >= cutoff else { return false }
                let detail = session.detailText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return detail.isEmpty
            }
            .prefix(50)

        var backfilled = 0
        for session in candidates {
            let detail = SessionDetailTextBuilder.build(session: session)
            guard detail.isEmpty == false else { continue }
            session.detailText = detail
            session.updatedAt = Date()
            backfilled += 1
            enqueueSession(session)
            #if DEBUG
            print("[SESSIONS][DETAIL_TEXT] backfill session=\(session.id) local_id=\(session.id.uuidString) len=\(detail.count)")
            #endif
        }

        if backfilled > 0 {
            try? modelContext.save()
        }
    }

    // MARK: - Builders

    private func buildSessionGraph(session: WorkoutSession, userId: UUID) -> SessionGraphPayload? {
        guard let ended = session.endedAt else { return nil }
        let sessionLocalId = session.id.uuidString
        let detailText: String?
        if let storedDetail = session.detailText?.trimmingCharacters(in: .whitespacesAndNewlines), storedDetail.isEmpty == false {
            detailText = storedDetail
        } else {
            let built = SessionDetailTextBuilder.build(session: session)
            detailText = built.isEmpty ? nil : built
        }
        #if DEBUG
        let detailLength = detailText?.count ?? 0
        if detailLength > 0 {
            print("[SESSIONS][DETAIL_TEXT] session=\(session.id) local_id=\(sessionLocalId) len=\(detailLength)")
        }
        #endif
        let sessionRow = RemoteSessionRow(
            id: session.id,
            userId: userId,
            localId: sessionLocalId.isEmpty ? session.id.uuidString : sessionLocalId,
            routineLocalId: session.routineTemplateId?.uuidString,
            routineTitle: session.routineTitle,
            weightUnit: session.weightUnitRaw,
            volumeValue: session.volumeValue,
            displayUnit: session.displayUnitRaw,
            startedAt: session.startedAt,
            endedAt: ended,
            totalSets: session.totalSets,
            totalReps: session.totalReps,
            totalVolumeKg: session.volumeKg,
            detailText: detailText,
            createdAt: session.startedAt,
            updatedAt: Date(),
            deletedAt: session.deletedAt
        )

        var exercises: [RemoteExerciseRow] = []
        var sets: [RemoteSetRow] = []
        for exercise in session.exercises.sorted(by: { $0.orderIndex < $1.orderIndex }) {
            let exerciseLocalId = exercise.id.uuidString
            let exRow = RemoteExerciseRow(
                id: exercise.id,
                sessionId: session.id,
                userId: userId,
                localId: exerciseLocalId.isEmpty ? exercise.id.uuidString : exerciseLocalId,
                exerciseName: exercise.name,
                sortOrder: exercise.orderIndex,
                createdAt: session.startedAt,
                updatedAt: Date(),
                deletedAt: exercise.deletedAt
            )
            exercises.append(exRow)
            for set in exercise.sets.sorted(by: { $0.createdAt < $1.createdAt }) {
                let setLocalId = set.id.uuidString
                let setRow = RemoteSetRow(
                    id: set.id,
                    sessionExerciseId: exercise.id,
                    userId: userId,
                    localId: setLocalId.isEmpty ? set.id.uuidString : setLocalId,
                    performedAt: set.createdAt,
                    weightKg: set.weightKg ?? 0,
                    reps: set.reps,
                    weightUnit: set.enteredUnitRaw,
                    enteredUnit: set.enteredUnitRaw,
                    enteredWeight: set.enteredWeight,
                    tag: set.tagRaw,
                    createdAt: set.createdAt,
                    updatedAt: Date(),
                    deletedAt: set.deletedAt
                )
                sets.append(setRow)
            }
        }
        return SessionGraphPayload(session: sessionRow, exercises: exercises, sets: sets)
    }

    private func buildRoutinePayload(store: RoutineStore, userId: UUID) -> RoutineSyncPayload {
        var routines: [RemoteRoutineRow] = []
        var routineExercises: [RemoteRoutineExerciseRow] = []
        var routineGroups: [RemoteRoutineGroupRow] = []

        if store.groupDisplayNames[RoutineStore.defaultUserGroupId] == nil {
            store.groupDisplayNames[RoutineStore.defaultUserGroupId] = "My Routines"
        }
        if store.groupDisplayNames[RoutineStore.coachGroupId] == nil {
            store.groupDisplayNames[RoutineStore.coachGroupId] = "Coach Suggested"
        }

        for (idx, routine) in store.routines.enumerated() {
            let localId = routine.safeLocalId
            let routineUUID = routine.localUUID
            let payload = RoutinePayload(
                workouts: routine.workouts.map { RoutineWorkoutPayload(id: $0.id, name: $0.name, wtsText: $0.wtsText, repsText: $0.repsText) },
                summary: routine.summary,
                expiresOnCompletion: routine.expiresOnCompletion,
                generatedForRange: routine.generatedForRange,
                coachName: routine.coachName,
                coachPlanId: routine.coachPlanId,
                source: routine.source
            )
            let routineRow = RemoteRoutineRow(
                id: routineUUID,
                userId: userId,
                localId: localId,
                ownerUserId: userId,
                groupId: routine.groupId.isEmpty ? RoutineStore.defaultUserGroupId : routine.groupId,
                title: routine.name,
                isCoachSuggested: routine.isCoachSuggested,
                sortIndex: idx,
                payload: payload,
                deletedAt: nil,
                createdAt: routine.createdAt,
                updatedAt: routine.updatedAt ?? Date()
            )
            routines.append(routineRow)

            for (wIdx, workout) in routine.workouts.enumerated() {
                let exRow = RemoteRoutineExerciseRow(
                    id: workout.id,
                    userId: userId,
                    routineId: routineUUID,
                    routineLocalId: localId,
                    localId: workout.id.uuidString,
                    exerciseName: workout.name,
                    sortOrder: wIdx,
                    sortIndex: wIdx,
                    deletedAt: nil,
                    createdAt: routine.createdAt,
                    updatedAt: routine.updatedAt ?? Date()
                )
                routineExercises.append(exRow)
            }
        }

        for (groupId, display) in store.groupDisplayNames {
            let stamp = store.groupUpdatedAt[groupId] ?? Date()
            store.groupUpdatedAt[groupId] = stamp
            let row = RemoteRoutineGroupRow(
                userId: userId,
                groupId: groupId,
                displayName: display,
                hidden: groupId == RoutineStore.coachGroupId ? store.hiddenCoachGroup : false,
                updatedAt: stamp,
                createdAt: stamp
            )
            routineGroups.append(row)
        }
        return RoutineSyncPayload(routines: routines, routineExercises: routineExercises, routineGroups: routineGroups)
    }

    private func currentUserSettingsRow(userId: UUID) -> RemoteUserSettingsRow {
        let defaults = UserDefaults.standard
        let weightUnit = defaults.string(forKey: "weightUnit")
        var pinned: [String]? = nil
        if let json = defaults.string(forKey: "pinned_exercise_ids"),
           let data = json.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            pinned = decoded
        }
        let updatedAt = Date()
        defaults.set(updatedAt, forKey: "user_settings.updated_at")
        return RemoteUserSettingsRow(
            userId: userId,
            weightUnit: weightUnit,
            pinnedExercises: pinned,
            statsShowMinimums: defaults.object(forKey: "statsShowMinimums") as? Bool,
            statsShowMuscles: defaults.object(forKey: "statsShowMuscles") as? Bool,
            statsShowSections: defaults.object(forKey: "statsShowSections") as? Bool,
            statsShowAlerts: defaults.object(forKey: "statsShowAlerts") as? Bool,
            updatedAt: updatedAt,
            createdAt: updatedAt
        )
    }

    // MARK: - Outbox helpers

    private func upsertOutbox(entity: OutboxEntity, localId: String, operation: String, payload: String) {
        let key = "\(entity.rawValue)::\(localId)"
        let existingItems = (try? modelContext.fetch(FetchDescriptor<SyncOutboxItem>())) ?? []
        if let existing = existingItems.first(where: { $0.dedupeKey == key }) {
            existing.payloadJSON = payload
            existing.operation = operation
            existing.updatedAt = Date()
            existing.retryCount = 0
            existing.nextAttemptAt = nil
            existing.lastError = nil
        } else {
            let item = SyncOutboxItem(
                entityType: entity.rawValue,
                entityLocalId: localId,
                operation: operation,
                payloadJSON: payload,
                createdAt: Date(),
                updatedAt: Date(),
                retryCount: 0,
                nextAttemptAt: nil,
                lastError: nil,
                dedupeKey: key
            )
            modelContext.insert(item)
        }
        try? modelContext.save()
    }

    // MARK: - Helpers

    private func refreshSession() async -> Bool {
        do {
            try await authStore?.supabaseClient?.auth.refreshSession()
            return true
        } catch {
            return false
        }
    }

    private func isUnauthorized(_ error: Error) -> Bool {
        let msg = error.localizedDescription.lowercased()
        return msg.contains("401") || msg.contains("unauthorized") || msg.contains("token")
    }

    private func isMissingExerciseNotesTable(_ error: Error) -> Bool {
        let msg = error.localizedDescription.lowercased()
        let tableMissing = msg.contains("exercise_notes") && (msg.contains("schema cache") || msg.contains("table") || msg.contains("relation") || msg.contains("pgrst202") || msg.contains("42p01"))
        return tableMissing
    }

    private func runSyncWithTimeout(timeout: TimeInterval) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { [weak self] in
                guard let self else { return false }
                await self.runSync()
                return true
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return false
            }
            let result = await group.next() ?? false
            group.cancelAll()
            return result
        }
    }

    private func pendingOutboxCount() -> Int {
        let descriptor = FetchDescriptor<SyncOutboxItem>()
        return (try? modelContext.fetchCount(descriptor)) ?? 0
    }

    private func latestOutboxError() -> String? {
        var descriptor = FetchDescriptor<SyncOutboxItem>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 20
        let items = (try? modelContext.fetch(descriptor)) ?? []
        return items.compactMap { $0.lastError }.first
    }

    #if DEBUG
    private func debugPrintOutbox(label: String) {
        let descriptor = FetchDescriptor<SyncOutboxItem>()
        let items = (try? modelContext.fetch(descriptor)) ?? []
        let errors = items.compactMap { $0.lastError }
        let nextReady = items.compactMap { $0.nextAttemptAt }.min()
        let dueIn = nextReady.map { max(0, Int($0.timeIntervalSinceNow)) } ?? 0
        print("\(label): total=\(items.count) withError=\(errors.count) nextReadyIn=\(dueIn)s")
    }

    private func debugPrintHydrationSummary(forceFull: Bool) {
        let userId = authStore?.currentUserId?.uuidString
        let scope = AtlasPersistence.scope(for: userId)
        let sessions = (try? modelContext.fetch(FetchDescriptor<WorkoutSession>())) ?? []
        let endedCount = sessions.filter { $0.endedAt != nil && $0.totalSets > 0 }.count
        print("[SYNC][HYDRATE][DEBUG] user=\(userId ?? "nil") store=\(scope.storeURL.path) endedSessions=\(endedCount) forceFull=\(forceFull)")
    }

    private func debugPrintCursors(label: String) {
        let defaults = UserDefaults.standard
        var snapshot: [String: String] = [:]
        for (table, base) in cursorBaseKeys {
            let key = cursorKey(for: table)
            if let value = defaults.string(forKey: key) {
                snapshot[base] = value
            }
        }
        print("[SYNC][CURSORS] \(label): \(snapshot)")
    }
    #endif
}

private extension SyncService {
    var isoFormatter: ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }
}
