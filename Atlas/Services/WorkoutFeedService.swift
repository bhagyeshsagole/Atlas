import OSLog
import Foundation
import Supabase

// MARK: - WorkoutFeedService
//
// History tab data source. Merges two sources:
//   • HealthKit  — paginated, read directly from HKHealthStore (no Supabase copy)
//   • Atlas      — user-logged workouts stored in Supabase (no apple_health_id)
//
// HealthKit is the source of truth for workout history.
// Supabase stores only Atlas-created workouts (templates, sets/reps, food logs).

@MainActor
@Observable
final class WorkoutFeedService {

    static let shared = WorkoutFeedService()

    private let supabase: SupabaseClient

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }
    private let hk = HealthKitService.shared

    // MARK: - State

    var feedItems: [WorkoutFeedItem] = []
    var isLoading: Bool = false
    var isLoadingMore: Bool = false
    var hasMore: Bool = true

    /// The saved workouts didn't load. The list then shows Health workouts and what was loaded before.
    private(set) var loadFailed = false

    /// Runs whose saved tag and notes were loaded for editing.
    private var runContextShown: Set<UUID> = []
    private var hasLoadedFeed = false
    private let pageSize = 200
    // Anchor for next HK page (startedAt of oldest item currently loaded)
    private var hkPageAnchor: Date? = nil
    // Cache of last successfully fetched Atlas workouts — used as fallback if refresh query is cancelled
    private var cachedAtlasItems: [WorkoutFeedItem] = []

    func forget() {
        feedItems = []
        cachedAtlasItems = []
        hkPageAnchor = nil
        hasMore = true
        hasLoadedFeed = false
        loadFailed = false
        runContextShown = []
    }

    // MARK: - Initial Load

    func loadFeedIfNeeded(userId: UUID) async {
        guard !hasLoadedFeed else { return }
        await loadFeed(userId: userId)
    }

    func loadFeed(userId: UUID) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        hkPageAnchor = nil
        hasMore = true
        feedItems = []

        let hkItems = await hk.fetchFeedPage(before: nil, limit: pageSize)
        let saved = await loadAtlasWorkouts(userId: userId)
        let atlasItems = saved ?? cachedAtlasItems
        guard supabase.isSignedIn(as: userId) else { return }

        hkPageAnchor = hkItems.last?.startedAt

        // If HK returned fewer than a full page, no more to load
        if hkItems.count < pageSize { hasMore = false }

        cachedAtlasItems = atlasItems
        feedItems = merge(hkItems, atlasItems)
        loadFailed = saved == nil && !Task.isCancelled
        // After a failure the next visit tries again.
        hasLoadedFeed = saved != nil
    }

    // MARK: - Load More (pagination)

    func loadMore(userId: UUID) async {
        guard !isLoadingMore, hasMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }

        let nextHKItems = await hk.fetchFeedPage(before: hkPageAnchor, limit: pageSize)
        guard supabase.isSignedIn(as: userId) else { return }
        hkPageAnchor = nextHKItems.last?.startedAt

        if nextHKItems.count < pageSize { hasMore = false }

        // Atlas workouts are already fully loaded — just append new HK items, re-merge
        let currentAtlas = feedItems.filter { $0.source == .atlas }
        let allHK = feedItems.filter { $0.source == .healthKit } + nextHKItems
        feedItems = merge(allHK, currentAtlas)
    }

    // MARK: - Refresh

    func refresh(userId: UUID) async {
        // HK fetch runs in the caller's task context (local, fast, fine to cancel).
        let hkItems = await hk.fetchFeedPage(before: nil, limit: pageSize)

        // Atlas Supabase fetch runs in a detached task so it is NOT a child of the
        // pull-to-refresh task. SwiftUI cancels the refreshable task when the gesture
        // ends, which would propagate cancellation to any child tasks — detached tasks
        // are immune to that cancellation.
        let atlasItems: [WorkoutFeedItem]? = await withCheckedContinuation { continuation in
            Task.detached { [weak self] in
                guard let self else {
                    continuation.resume(returning: nil)
                    return
                }
                let items = await self.loadAtlasWorkouts(userId: userId)
                continuation.resume(returning: items)
            }
        }

        guard supabase.isSignedIn(as: userId) else { return }
        // Keep the last list only if the request failed.
        let resolvedAtlas = atlasItems ?? cachedAtlasItems
        loadFailed = atlasItems == nil && !Task.isCancelled
        cachedAtlasItems = resolvedAtlas

        hkPageAnchor = hkItems.last?.startedAt
        hasMore = hkItems.count >= pageSize

        feedItems = merge(hkItems, resolvedAtlas)
        AppLogger.workout.info("[History] Refresh: \(hkItems.count) HealthKit + \(resolvedAtlas.count) Atlas workouts loaded")
    }

    // MARK: - Delete Atlas Workout

    func deleteWorkout(workoutId: UUID, userId: UUID) async throws {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        // The database removes the sets, run and climbs with the workout. Deleting them first could empty a
        // workout that then stays.
        let remove = { [supabase] () async throws -> Void in
            try await supabase
                .from("workouts")
                .delete()
                .eq("id", value: workoutId.uuidString)
                .eq("user_id", value: userIdValue)
                .execute()
        }
        // A session that this phone didn't send yet would otherwise arrive after its deletion.
        if let stores = AthleteSession.shared.stores, stores.account == userId {
            try await stores.history.delete(workoutId, onServer: remove)
        } else {
            try await remove()
        }

        feedItems.removeAll { $0.id == workoutId }
        await AtlasSpotlightIndexer.shared.deleteWorkout(id: workoutId)
        await WidgetSnapshotBuilder.shared.refresh(userId: userId)
    }

    // MARK: - Context Sets (for Atlas workouts)

    struct ContextSetInput {
        let exerciseId: UUID
        let weightLb: Double?
        let reps: Int?
        let isWarmup: Bool
        let rpe: Double?
    }

    func addContextSets(workoutId: UUID, entries: [ContextSetInput]) async throws {
        guard !entries.isEmpty else { return }

        struct ExistingSetRow: Decodable {
            let exercise_id: UUID
            let set_number: Int
        }

        struct SetInsert: Encodable {
            let id: UUID
            let workout_id: UUID
            let exercise_id: UUID
            let set_number: Int
            let weight_kg: Double?
            let weight_lb: Double?
            let reps: Int?
            let is_warmup: Bool
            let rpe: Double?
            let created_at: Date
        }

        let existing: [ExistingSetRow] = try await supabase
            .from("workout_sets")
            .select("exercise_id, set_number")
            .eq("workout_id", value: workoutId.uuidString)
            .execute()
            .value

        var maxSetByExercise: [UUID: Int] = [:]
        for row in existing {
            maxSetByExercise[row.exercise_id] = max(maxSetByExercise[row.exercise_id] ?? 0, row.set_number)
        }

        let now = Date()
        var rows: [SetInsert] = []
        for entry in entries {
            let nextSet = (maxSetByExercise[entry.exerciseId] ?? 0) + 1
            maxSetByExercise[entry.exerciseId] = nextSet
            let kg = entry.weightLb.map { WeightConversion.kg(fromLb: $0) }
            rows.append(SetInsert(
                id: UUID(),
                workout_id: workoutId,
                exercise_id: entry.exerciseId,
                set_number: nextSet,
                weight_kg: kg,
                weight_lb: entry.weightLb,
                reps: entry.reps,
                is_warmup: entry.isWarmup,
                rpe: entry.rpe,
                created_at: SetTime.at(rows.count, from: now)
            ))
        }

        try await supabase
            .from("workout_sets")
            .insert(rows)
            .execute()
    }

    // MARK: - Private: Load Atlas workouts from Supabase

    /// Nil when the request failed, which is different from having no workouts.
    private func loadAtlasWorkouts(userId: UUID) async -> [WorkoutFeedItem]? {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        do {
            // Every saved workout, merged with Health or not, with its run and sets in the same request.
            let rows: [WorkoutFeedRowFull] = try await Pages.all(of: pageSize) { first, last in
                try await supabase
                    .from("workouts")
                    .select("""
                    id, workout_type, workout_subtype, title, started_at, ended_at, duration_seconds, calories_burned, notes, apple_health_id, \
                    run_details(distance_km, avg_pace_sec_per_km, avg_heart_rate, elevation_gain_m), workout_sets(exercise_id)
                    """)
                    .eq("user_id", value: userIdValue)
                    .order("started_at", ascending: false).order("id")
                    .range(from: first, to: last)
                    .execute()
                    .value
            }

            return rows.compactMap { row in
                guard let startDate = Timestamp.date(row.started_at) else { return nil }

                let endDate = row.ended_at.flatMap(Timestamp.date)

                var runStats: RunStats? = nil
                if let rd = row.run_details {
                    runStats = RunStats(
                        distanceKm: rd.distance_km,
                        avgPaceSecPerKm: rd.avg_pace_sec_per_km,
                        avgHeartRate: rd.avg_heart_rate,
                        elevationGainM: rd.elevation_gain_m
                    )
                }

                var liftStats: LiftStats? = nil
                if row.workout_type == "lift" {
                    let sets = row.workout_sets
                    liftStats = LiftStats(
                        exerciseCount: Set(sets.map { $0.exercise_id }).count,
                        totalSets: sets.count
                    )
                }

                let displayTitle = row.title ?? Self.defaultTitle(type: row.workout_type, subtype: row.workout_subtype)

                return WorkoutFeedItem(
                    id: row.id,
                    workoutType: row.workout_type,
                    workoutSubtype: row.workout_subtype,
                    title: displayTitle,
                    startedAt: startDate,
                    endedAt: endDate,
                    durationSeconds: row.duration_seconds,
                    caloriesBurned: row.calories_burned,
                    source: .atlas,
                    runStats: runStats,
                    liftStats: liftStats,
                    notes: row.notes,
                    appleHealthId: row.apple_health_id
                )
            }
        } catch {
            AppLogger.workout.error("[WorkoutFeedService] loadAtlasWorkouts failed: \(error)")
            return nil
        }
    }

    // MARK: - Merge HK + Atlas, newest-first
    // Merged Atlas workouts (apple_health_id set) hide the corresponding HK entry from the feed.

    private func merge(_ hkItems: [WorkoutFeedItem], _ atlasItems: [WorkoutFeedItem]) -> [WorkoutFeedItem] {
        // Collect HK UUIDs that are already absorbed by a merged Atlas workout
        let absorbedHKIds = Set(atlasItems.compactMap { $0.appleHealthId?.lowercased() })
        let filteredHK = hkItems.filter { !absorbedHKIds.contains($0.id.uuidString.lowercased()) }
        return (filteredHK + atlasItems).sorted { $0.startedAt > $1.startedAt }
    }

    // MARK: - Merge Atlas workout with a HealthKit workout

    /// Patches the Atlas workout in Supabase with HK data (duration, calories, apple_health_id).
    func mergeAtlasWithHealthKit(
        atlasId: UUID,
        hkItem: WorkoutFeedItem,
        userId: UUID
    ) async throws {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        struct HKPatch: Encodable {
            let apple_health_id: String
            let duration_seconds: Int?
            let calories_burned: Double?
        }
        let patch = HKPatch(
            apple_health_id: hkItem.id.uuidString.lowercased(),
            duration_seconds: hkItem.durationSeconds,
            calories_burned: hkItem.caloriesBurned
        )
        try await supabase
            .from("workouts")
            .update(patch)
            .eq("id", value: atlasId.uuidString)
            .eq("user_id", value: userIdValue)
            .execute()

        AppLogger.workout.debug("[Merge] Combined Atlas workout with Health workout. apple_health_id: \(hkItem.id.uuidString.lowercased(), privacy: .private(mask: .hash))")
        await loadFeed(userId: userId)
    }

    /// Returns ALL eligible merge candidates for a given Atlas workout (within 2 hours).
    /// Eligible = HK workouts OR other Atlas workouts (not Health+Health).
    func mergeCandidates(for atlasItem: WorkoutFeedItem) -> [WorkoutFeedItem] {
        let window: TimeInterval = 2 * 60 * 60
        return feedItems.filter { candidate in
            guard candidate.id != atlasItem.id else { return false }
            // Health+Health merges are forbidden
            if candidate.source == .healthKit && atlasItem.source == .healthKit { return false }
            // At least one must be atlas
            guard atlasItem.source == .atlas || candidate.source == .atlas else { return false }
            let overlap = abs(candidate.startedAt.timeIntervalSince(atlasItem.startedAt))
            return overlap < window
        }
    }

    /// Returns HK items within 30 min of the given Atlas item (for auto-suggestion banner).
    func candidateHKMatches(for atlasItem: WorkoutFeedItem) -> [WorkoutFeedItem] {
        let window: TimeInterval = 30 * 60
        return feedItems.filter { hk in
            guard hk.source == .healthKit else { return false }
            let overlap = abs(hk.startedAt.timeIntervalSince(atlasItem.startedAt))
            return overlap < window
        }
    }

    // MARK: - Run Details (tag + notes)

    struct RunDetailsContext {
        let workoutId: UUID
        let workoutSubtype: String?
        let notes: String?
    }

    func fetchRunDetailsContext(for item: WorkoutFeedItem, userId: UUID) async -> RunDetailsContext? {
        let details = WorkoutDetails(account: userId, client: supabase)
        do {
            let workout = item.source == .atlas ? try await details.workout(item.id) : try await details.workout(health: item.id)
            runContextShown.insert(item.id)
            return workout.map { RunDetailsContext(workoutId: $0.id, workoutSubtype: $0.workout_subtype, notes: $0.notes) }
        } catch {
            AppLogger.workout.error("[RunDetails] fetch context failed: \(error)")
            return nil
        }
    }

    func saveRunDetails(
        for item: WorkoutFeedItem,
        userId: UUID,
        workoutSubtype: String?,
        notes: String?
    ) async throws {
        struct Row: Decodable { let id: UUID }
        struct WorkoutPatch: Encodable {
            let workout_subtype: OrNull<String>?
            let notes: OrNull<String>?
        }
        struct RunDetailsUpsert: Encodable {
            let workout_id: String
            let distance_km: Double
            let avg_pace_sec_per_km: Int?
            let avg_heart_rate: Int?
            let elevation_gain_m: Double?
        }

        let userIdValue = userId.atlasId
        let trimmedNotes: String? = {
            guard let notes else { return nil }
            let cleaned = notes.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }()
        let subtype = workoutSubtype?.trimmingCharacters(in: .whitespacesAndNewlines)

        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: userIdValue)
        let details = WorkoutDetails(account: userId, client: supabase)
        let workoutId = item.source == .atlas ? item.id : try await details.saved(for: item)
        let shown = runContextShown.contains(item.id)
        let patch = WorkoutPatch(workout_subtype: OrNull(subtype, shown: shown), notes: OrNull(trimmedNotes, shown: shown))
        // The server answers an empty update with no rows, as if the workout were gone.
        if patch.workout_subtype != nil || patch.notes != nil {
            let changed: [Row] = try await supabase
                .from("workouts")
                .update(patch)
                .eq("id", value: workoutId)
                .eq("user_id", value: userIdValue)
                .select("id")
                .execute()
                .value
            if changed.isEmpty { throw WorkoutDetails.Failure.notFound }
        }

        if let run = item.runStats {
            let runUpsert = RunDetailsUpsert(
                workout_id: workoutId.atlasId,
                distance_km: max(run.distanceKm, 0.01),
                avg_pace_sec_per_km: run.avgPaceSecPerKm,
                avg_heart_rate: run.avgHeartRate,
                elevation_gain_m: run.elevationGainM
            )
            _ = try await supabase
                .from("run_details")
                .upsert(runUpsert, onConflict: "workout_id")
                .execute()
        }

        AppLogger.workout.info("[RunDetails] Saved on Supabase: user_id=\(userIdValue, privacy: .private(mask: .hash)), workout_id=\(workoutId.atlasId, privacy: .private(mask: .hash)), subtype=\(subtype ?? "nil", privacy: .private)")
    }

    // MARK: - Helpers

    static func defaultTitle(type: String, subtype: String?) -> String {
        if let sub = subtype, !sub.isEmpty {
            let hiddenSubtypes: Set<String> = ["none", "no_tag", "untagged"]
            if hiddenSubtypes.contains(sub.lowercased()) {
                switch type {
                case "lift":  return "Strength Training"
                case "run":   return "Run"
                case "swim":  return "Swim"
                case "cycle": return "Cycling"
                default:      return "Workout"
                }
            }
            return sub
                .split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
        switch type {
        case "lift":  return "Strength Training"
        case "run":   return "Run"
        case "swim":  return "Swim"
        case "cycle": return "Cycling"
        default:      return "Workout"
        }
    }
}

extension Notification.Name {
    static let atlasWorkoutsDidSync = Notification.Name("atlasWorkoutsDidSync")
    static let runGoalsDidUpdate = Notification.Name("runGoalsDidUpdate")
    static let liftGoalsDidUpdate = Notification.Name("liftGoalsDidUpdate")
}
