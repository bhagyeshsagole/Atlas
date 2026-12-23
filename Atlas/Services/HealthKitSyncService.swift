import OSLog
import Foundation
import HealthKit
import Supabase

// MARK: - HealthKitSyncService
// Imports Apple Health workouts into Atlas in batches of 20. The first import
// reads the full history. Later imports read recent workouts and earlier failures.

@MainActor
final class HealthKitSyncService {

    static let shared = HealthKitSyncService()

    private let ledger: HealthWorkoutLedger
    private var running: [UUID: Task<SyncResult, Never>] = [:]

    private init() {
        ledger = HealthWorkoutLedger(supabase: SupabaseService.shared.client)
    }

    nonisolated static func progressKey(for account: UUID) -> String { "health-import-\(account.atlasId).json" }

    // MARK: - Progress callback type

    typealias ProgressHandler = @Sendable (_ processed: Int, _ total: Int, _ saved: Int, _ failed: Int) -> Void

    struct SyncResult: Sendable {
        var fetched = 0
        var processed = 0
        var saved = 0
        var failed = 0
        var skippedDuplicates = 0
        var totalInDatabase = 0
        /// Health or the account could not be read, or the account changed.
        var interrupted = false
    }

    // MARK: - Smart Sync (entry point)

    /// Imports what this account does not have yet. A second call for the same
    /// account joins the import that is already running.
    @discardableResult
    func smartSync(userId: UUID, onProgress: ProgressHandler? = nil) async -> SyncResult {
        guard HealthKitService.shared.isAvailable else { return SyncResult() }
        if let task = running[userId] { return await task.value }
        let task = Task { await sync(userId: userId, onProgress: onProgress) }
        running[userId] = task
        defer { running[userId] = nil }
        return await task.value
    }

    private func sync(userId: UUID, onProgress: ProgressHandler?) async -> SyncResult {
        ErrorMonitoring.breadcrumb(feature: "health", operation: "healthkit_sync_started")
        let key = Self.progressKey(for: userId)
        let isCurrent = { SupabaseService.shared.currentUserId == userId.atlasId }
        var result = SyncResult()
        do {
            let progress = try ProtectedFileStore.read(WorkoutImport.Progress.self, key: key) ?? .init()
            let outcome = try await WorkoutImport(
                account: userId, source: HealthWorkoutSource(), ledger: ledger,
                isCurrent: isCurrent, keep: { ProtectedFileStore.save($0, key: key) }
            ).run(from: progress) { onProgress?($0.processed, $0.found, $0.saved, $0.failed) }
            result = SyncResult(fetched: outcome.found, processed: outcome.processed, saved: outcome.saved,
                                failed: outcome.failed, skippedDuplicates: outcome.duplicates)
            result.totalInDatabase = try await ledger.count(for: userId)
        } catch {
            result.interrupted = true
            if !(error is CancellationError) {
                AppLogger.health.error("[Sync] Import stopped: \(error)")
                ErrorMonitoring.capture(error, feature: "health", operation: "import_healthkit_history")
            }
        }
        guard isCurrent() else { return result }
        NotificationCenter.default.post(name: .atlasWorkoutsDidSync, object: userId)
        await WidgetSnapshotBuilder.shared.refresh(userId: userId)
        await AtlasSpotlightIndexer.shared.reindexRecentWorkouts(userId: userId)
        let incomplete = result.interrupted || result.failed > 0
        ErrorMonitoring.breadcrumb(
            feature: "health",
            operation: incomplete ? "healthkit_sync_completed_with_failures" : "healthkit_sync_completed",
            level: incomplete ? .warning : .info
        )
        return result
    }

    // MARK: - Backward compatibility (used by WorkoutFeedService.syncAndRefresh)

    @discardableResult
    func syncRecentWorkouts(days: Int = 7, userId: UUID) async -> Int {
        let result = await smartSync(userId: userId)
        return result.saved
    }
}

// MARK: - Health side

/// Keeps the Health records between listing them and reading their details, which is slower.
@MainActor
private final class HealthWorkoutSource: WorkoutImport.Source {
    private var records: [UUID: HKWorkout] = [:]

    func workouts(since start: Date?) async throws -> [WorkoutImport.Item] {
        let workouts = try await HealthKitService.shared.workouts(since: start)
        records = Dictionary(workouts.map { ($0.uuid, $0) }, uniquingKeysWith: { first, _ in first })
        return workouts.map { .init(id: $0.uuid, start: $0.startDate) }
    }

    func details(for items: [WorkoutImport.Item]) async -> [HKWorkoutSummary] {
        await HealthKitService.shared.buildSummaries(from: items.compactMap { records[$0.id] })
    }
}

// MARK: - Atlas side

/// Every request names the account, in addition to the row policies on the server.
@MainActor
struct HealthWorkoutLedger: WorkoutImport.Ledger {
    /// The server returns at most this many rows for one request.
    static let pageSize = 1000

    let supabase: SupabaseClient

    enum Failure: Error { case alreadyLinked, missingWorkout }

    private struct IDRow: Decodable { let id: UUID }

    func savedIDs(for account: UUID) async throws -> Set<UUID> {
        struct Row: Decodable { let apple_health_id: String }
        var ids: Set<UUID> = []
        var start = 0
        while true {
            let rows: [Row] = try await supabase
                .from("workouts")
                .select("apple_health_id")
                .eq("user_id", value: account.atlasId)
                .not("apple_health_id", operator: .is, value: AnyJSON.null)
                .order("id")
                .range(from: start, to: start + Self.pageSize - 1)
                .execute()
                .value
            ids.formUnion(rows.compactMap { UUID(uuidString: $0.apple_health_id) })
            guard rows.count == Self.pageSize else { return ids }
            start += Self.pageSize
        }
    }

    func count(for account: UUID) async throws -> Int {
        try await supabase
            .from("workouts")
            .select("id", head: true, count: .exact)
            .eq("user_id", value: account.atlasId)
            .execute()
            .count ?? 0
    }

    func unlinked(from start: Date, to end: Date, for account: UUID) async throws -> [WorkoutImport.Logged] {
        struct Row: Decodable {
            let id: UUID
            let workout_type: String
            let started_at: String
            let ended_at: String?
        }
        let rows: [Row] = try await supabase
            .from("workouts")
            .select("id, workout_type, started_at, ended_at")
            .eq("user_id", value: account.atlasId)
            .is("apple_health_id", value: nil)
            .gte("started_at", value: isoString(start))
            .lte("started_at", value: isoString(end))
            .execute()
            .value
        return rows.compactMap { row in
            guard let started = parseISO(row.started_at) else { return nil }
            return .init(id: row.id, type: row.workout_type, start: started,
                         end: row.ended_at.flatMap(parseISO) ?? started)
        }
    }

    func link(_ workout: HKWorkoutSummary, to logged: UUID, for account: UUID) async throws {
        struct Patch: Encodable {
            let apple_health_id: String
            let calories_burned: Double?
            let duration_seconds: Int
        }
        let rows: [IDRow] = try await supabase
            .from("workouts")
            .update(Patch(apple_health_id: workout.hkUUID.atlasId, calories_burned: workout.activeCalories,
                          duration_seconds: Int(workout.durationSeconds)))
            .eq("id", value: logged.atlasId)
            .eq("user_id", value: account.atlasId)
            .is("apple_health_id", value: nil)
            .select("id")
            .execute()
            .value
        guard !rows.isEmpty else { throw Failure.alreadyLinked }
        try await saveRunDetails(workout.runDetails, for: logged)
    }

    func insert(_ workout: HKWorkoutSummary, for account: UUID) async throws -> Bool {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let workout_type: String
            let workout_subtype: String?
            let started_at: String
            let ended_at: String
            let duration_seconds: Int
            let calories_burned: Double?
            let apple_health_id: String
        }
        let id = UUID()
        let category = HealthBridge.category(of: workout.workoutType)
        do {
            try await supabase.from("workouts").insert(Row(
                id: id, user_id: account.atlasId,
                workout_type: category.type, workout_subtype: category.subtype,
                started_at: isoString(workout.startDate), ended_at: isoString(workout.endDate),
                duration_seconds: Int(workout.durationSeconds), calories_burned: workout.activeCalories,
                apple_health_id: workout.hkUUID.atlasId
            )).execute()
        } catch let error as PostgrestError where error.code == "23505" {
            // The unique index on account and Health ID caught a second device.
            return false
        }
        try await saveRunDetails(workout.runDetails, for: id)
        return true
    }

    func complete(_ workout: HKWorkoutSummary, for account: UUID) async throws {
        let rows: [IDRow] = try await supabase
            .from("workouts")
            .select("id")
            .eq("user_id", value: account.atlasId)
            .eq("apple_health_id", value: workout.hkUUID.atlasId)
            .limit(1)
            .execute()
            .value
        guard let row = rows.first else { throw Failure.missingWorkout }
        try await saveRunDetails(workout.runDetails, for: row.id)
    }

    // MARK: - Run Details

    private func saveRunDetails(_ run: HKRunDetails?, for workout: UUID) async throws {
        guard let run else { return }
        struct Row: Encodable {
            var id: UUID?
            var workout_id: UUID?
            let distance_km: Double
            let avg_pace_sec_per_km: Int?
            let avg_heart_rate: Int?
            let max_heart_rate: Int?
            let elevation_gain_m: Double?
            let splits_json: [KmSplit]?
        }
        var row = Row(distance_km: run.distanceKm, avg_pace_sec_per_km: run.avgPaceSecPerKm,
                      avg_heart_rate: run.avgHeartRate.map(Int.init), max_heart_rate: run.maxHeartRate.map(Int.init),
                      elevation_gain_m: run.elevationGainM, splits_json: run.splits.isEmpty ? nil : run.splits)
        // Update first and keep the existing row ID. Insert only if the workout has no details.
        let updated: [IDRow] = try await supabase
            .from("run_details")
            .update(row)
            .eq("workout_id", value: workout.atlasId)
            .select("id")
            .execute()
            .value
        guard updated.isEmpty else { return }
        row.id = UUID()
        row.workout_id = workout
        try await supabase.from("run_details").insert(row).execute()
    }

    // MARK: - ISO helpers

    private func parseISO(_ value: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = full.date(from: value) { return d }
        let basic = ISO8601DateFormatter()
        basic.formatOptions = [.withInternetDateTime]
        return basic.date(from: value)
    }

    private func isoString(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
}
