//
//  HistoryStore.swift
//  Atlas
//
//  What this file is:
//  - Central SwiftData writer/reader for workout sessions, exercises, sets, and calendar data.
//
//  Where it’s used:
//  - Injected from `AtlasApp` and called by logging screens (WorkoutSessionView), home calendar, and history lists.
//
//  Called from:
//  - `ContentView` runs repair on appear; `WorkoutSessionView` uses it to start/end sessions and add sets; `DevHistorySeeder` seeds via this store.
//
//  Key concepts:
//  - `ModelContext` is the SwiftData connection for reading/writing persisted models.
//  - Methods here mutate data and then save; SwiftUI views observing the data update automatically.
//
//  Safe to change:
//  - Add new helper queries, adjust debug logs, or expand calculations if you also handle migrations.
//
//  NOT safe to change:
//  - Delete or skip `saveContext()` calls; writes would be lost.
//  - Remove the discard rule for zero-set sessions without checking UI expectations.
//
//  Common bugs / gotchas:
//  - Forgetting to fetch via `FetchDescriptor` can lead to stale data; always operate on the live context.
//  - Editing totals without recalculating volume can desync stats.
//
//  DEV MAP:
//  - See: DEV_MAP.md → C) Workout Sessions / History (real performance logs)
//
// FLOW SUMMARY:
// WorkoutSessionView starts/ends sessions → HistoryStore saves sets and totals → SwiftData persists → HomeView/History views query HistoryStore/SwiftData for calendar + cards.
//

import Foundation
import Combine
import SwiftData
import Supabase

/// Minimal remote history graph used when importing sessions pulled from Supabase.
/// Kept local to avoid target-membership issues; mirror fields the sync layer returns.
struct RemoteSessionGraph {
    struct Session: Codable {
        let id: UUID
        let routine_id: UUID?
        let routine_title: String
        let started_at: Date
        let ended_at: Date?
        let total_sets: Int
        let total_reps: Int
        let total_volume_kg: Double
        let detail_text: String?
    }

    struct Exercise: Codable {
        let id: UUID
        let session_id: UUID?
        let exercise_name: String
        let sort_index: Int
    }

    struct Set: Codable {
        let id: UUID
        let exercise_log_id: UUID
        let reps: Int
        let weight_kg: Double
        let tag: String?
        let created_at: Date?
    }
}

/// DEV MAP: History writes/reads live here (queries, discard rules, calendar data).
/// DEV NOTE: ALL history writes go through HistoryStore so UI + AI always agree.
/// DEV NOTE: Queries avoid #Predicate macros to prevent SwiftData macro compiler issues.
@MainActor
final class HistoryStore: ObservableObject {
    private let modelContext: ModelContext // Shared SwiftData context injected at app boot.
    private let calendar = Calendar.current
    private var cloudSyncService: CloudSyncService?
    weak var cloudSyncCoordinator: CloudSyncCoordinator?
    weak var syncService: SyncService?

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    func configureCloudSync(client: SupabaseClient?) {
        guard let client else {
            cloudSyncService = nil
            return
        }
        cloudSyncService = CloudSyncService(client: client)
    }

    func configureCloudSyncCoordinator(_ coordinator: CloudSyncCoordinator?) {
        cloudSyncCoordinator = coordinator
    }

    func configureSyncService(_ service: SyncService?) {
        syncService = service
    }

    /// Notify observers that data may have changed (e.g., after hydration from server).
    func notifyDataChanged() {
        objectWillChange.send()
        #if DEBUG
        print("[STATS] HistoryStore.notifyDataChanged triggered")
        #endif
    }

    func startSession(
        routineId: UUID?,
        routineTitle: String,
        exercises: [String],
        routineTemplateId: UUID? = nil,
        weightUnit: WorkoutUnits = .kg
    ) -> WorkoutSession {
        // Re-entrancy guard: reuse any active draft for the same routine to avoid duplicate starts.
        if let active = existingActiveSession(routineId: routineId, routineTitle: routineTitle) {
            return active
        }

        let session = WorkoutSession(
            routineId: routineId,
            routineTemplateId: routineTemplateId ?? routineId,
            routineTitle: routineTitle,
            weightUnit: weightUnit,
            displayUnit: weightUnit,
            volumeValue: 0,
            startedAt: Date(),
            endedAt: nil,
            totalSets: 0,
            totalReps: 0,
            volumeKg: 0,
            aiPostSummaryText: "",
            aiPostSummaryJSON: "",
            rating: nil,
            isCompleted: false,
            exercises: []
        )

        for (index, name) in exercises.enumerated() {
            let exercise = ExerciseLog(name: name, orderIndex: index, session: session)
            session.exercises.append(exercise)
        }

        modelContext.insert(session)
        saveContext(reason: "startSession")

        #if DEBUG
        let exerciseList = exercises.joined(separator: ", ")
        print("[HISTORY] start session id=\(session.id) routine=\(routineTitle) exercises=\(exerciseList)")
        #endif

        return session
    }

    func addSet(
        session: WorkoutSession,
        exerciseName: String,
        orderIndex: Int,
        tag: SetTag,
        weightKg: Double?,
        reps: Int,
        enteredUnit: WorkoutUnits = .kg,
        enteredWeight: Double? = nil
    ) {
        // Try to reuse an exercise by order, then by name, else make a new exercise row.
        let exerciseLog = session.exercises.first(where: { $0.orderIndex == orderIndex })
            ?? session.exercises.first(where: { $0.name.caseInsensitiveCompare(exerciseName) == .orderedSame })
            ?? {
                let newExercise = ExerciseLog(name: exerciseName, orderIndex: orderIndex, session: session)
                session.exercises.append(newExercise)
                return newExercise
            }()

        let set = SetLog(tag: tag.rawValue, weightKg: weightKg, reps: reps, enteredUnit: enteredUnit, enteredWeight: enteredWeight, createdAt: Date(), exercise: exerciseLog)
        exerciseLog.sets.append(set)
        exerciseLog.updatedAt = Date()
        session.updatedAt = Date()

        saveContext(reason: "addSet")

        #if DEBUG
        let weightDisplay = weightKg.map { String(format: "%.2f", $0) } ?? "nil"
        let enteredDisplay = enteredWeight.map { String(format: "%.2f %@", $0, enteredUnit.label) } ?? "nil"
        let totalSetCount = session.exercises.reduce(0) { $0 + $1.sets.count }
        print("[HISTORY] addSet session=\(session.id) ex=\(exerciseName) tag=\(tag.rawValue) kg=\(weightDisplay) entered=\(enteredDisplay) reps=\(reps)")
        print("[HISTORY] session now has sets=\(totalSetCount)")
        #endif
    }

    func deleteSet(_ set: SetLog, from session: WorkoutSession) {
        guard let exercise = set.exercise else { return }
        exercise.sets.removeAll { $0.id == set.id }
        modelContext.delete(set)
        saveContext(reason: "deleteSet")
        #if DEBUG
        let totalSetCount = session.exercises.reduce(0) { $0 + $1.sets.count }
        print("[HISTORY] deleteSet session=\(session.id) ex=\(exercise.name) remainingSets=\(exercise.sets.count) totalSessionSets=\(totalSetCount)")
        #endif
    }

    /// Returns true if the session was stored, false if discarded for zero sets.
    func endSession(session: WorkoutSession) -> Bool {
        let registeredSession: WorkoutSession? = modelContext.registeredModel(for: session.id)
        guard let liveSession = resolvedSession(for: session.id) ?? registeredSession ?? (session.modelContext != nil ? session : nil) else {
            #if DEBUG
            print("[HISTORY][ERROR] end session failed: session not found id=\(session.id)")
            #endif
            return false
        }

        if liveSession.isCompleted || liveSession.endedAt != nil {
            #if DEBUG
            print("[HISTORY] end session already completed id=\(liveSession.id)")
            #endif
            return true
        }

        let totals = computeTotals(for: liveSession)

        liveSession.totalSets = totals.sets
        liveSession.totalReps = totals.reps
        liveSession.volumeKg = totals.volumeKg
        liveSession.volumeValue = totals.volumeValue

        liveSession.endedAt = Date()
        liveSession.isCompleted = true
        if let end = liveSession.endedAt {
            liveSession.durationSeconds = max(0, Int(end.timeIntervalSince(liveSession.startedAt)))
        }

        let detail = SessionDetailTextBuilder.build(session: liveSession)
        #if DEBUG
        print("[SESSIONS][DETAIL_TEXT] session=\(liveSession.id) local_id=\(liveSession.id.uuidString) len=\(detail.count)")
        #endif
        liveSession.detailText = detail.isEmpty ? nil : detail
        liveSession.updatedAt = Date()
        let saved = saveContext(reason: "endSession")

        #if DEBUG
        logPersistenceCheck(for: liveSession.id)
        if saved {
            print("[HISTORY] end session id=\(liveSession.id) stored=true sets=\(totals.sets) reps=\(totals.reps) volumeKg=\(String(format: "%.2f", totals.volumeKg))")
        }
        #endif

        if saved, totals.sets > 0, let coordinator = cloudSyncCoordinator {
            if let summary = liveSession.cloudSummary {
                Task.detached {
                    await coordinator.sync(summary: summary)
                }
            }
        }

        if saved, totals.sets > 0 {
            #if DEBUG
            print("[STATS] endSession completed, triggering stats refresh for session \(liveSession.id)")
            print("[SYNC][ENQUEUE] endSession: enqueue outbox item for workout_session + session_exercises + set_logs for session \(liveSession.id)")
            #endif
            // Notify observers (e.g., StatsView) that data has changed
            notifyDataChanged()
            Task.detached { [weak syncService] in
                await syncService?.enqueueSession(liveSession)
                await syncService?.processOutboxAndPull()
            }
        }

        return saved
    }

    func endedSessions(after date: Date?, limit: Int = 50) -> [WorkoutSession] {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .forward)]
        )
        descriptor.fetchLimit = limit * 2
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        let filtered = fetched.filter {
            guard let ended = $0.endedAt else { return false }
            guard $0.totalSets > 0 else { return false }
            guard $0.isHidden == false else { return false }
            guard $0.deletedAt == nil else { return false }
            if let date { return ended > date }
            return true
        }
        return Array(filtered.prefix(limit))
    }

    func sessionExists(id: UUID) -> Bool {
        var descriptor = FetchDescriptor<WorkoutSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.fetchLimit = 50
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        return fetched.contains { $0.id == id }
    }

    func deleteSession(_ session: WorkoutSession) async -> String? {
        #if DEBUG
        print("[HISTORY][DELETE] starting delete for session=\(session.id) syncService=\(syncService != nil)")
        #endif

        // If no sync service, still allow local delete but log warning
        guard let syncService else {
            #if DEBUG
            print("[HISTORY][DELETE] no syncService, performing local-only delete")
            #endif
            modelContext.delete(session)
            saveContext(reason: "deleteSessionLocalOnly")
            notifyDataChanged()
            return nil
        }

        let (success, errorMessage) = await syncService.deleteRemoteSession(sessionId: session.id)
        if success {
            modelContext.delete(session)
            saveContext(reason: "deleteSessionRemote")
            notifyDataChanged()
            #if DEBUG
            print("[HISTORY][DELETE] success session=\(session.id)")
            #endif
        } else {
            #if DEBUG
            print("[HISTORY][DELETE] remote delete failed session=\(session.id), keeping local")
            #endif
        }
        return success ? nil : (errorMessage ?? "Delete failed. Try again.")
    }

    func importRemoteSession(
        session: RemoteSessionGraph.Session,
        exercises: [RemoteSessionGraph.Exercise],
        sets: [RemoteSessionGraph.Set]
    ) {
        guard sessionExists(id: session.id) == false else { return }
        let newSession = WorkoutSession(
            id: session.id,
            routineId: session.routine_id,
            routineTemplateId: session.routine_id,
            routineTitle: session.routine_title,
            startedAt: session.started_at,
            endedAt: session.ended_at,
            totalSets: session.total_sets,
            totalReps: session.total_reps,
            volumeKg: session.total_volume_kg,
            aiPostSummaryText: "",
            aiPostSummaryJSON: "",
            rating: nil,
            isCompleted: true,
            durationSeconds: session.ended_at != nil ? Int(session.ended_at!.timeIntervalSince(session.started_at)) : nil,
            aiPostSummaryGeneratedAt: nil,
            aiPostSummaryModel: nil,
            detailText: session.detail_text,
            exercises: []
        )
        modelContext.insert(newSession)

        var exMap: [UUID: ExerciseLog] = [:]
        for ex in exercises {
            let exModel = ExerciseLog(id: ex.id, name: ex.exercise_name, orderIndex: ex.sort_index, session: newSession, sets: [])
            exMap[ex.id] = exModel
            newSession.exercises.append(exModel)
        }

        for set in sets {
            guard let exModel = exMap[set.exercise_log_id] else { continue }
            let setModel = SetLog(
                id: set.id,
                tag: set.tag ?? "S",
                weightKg: set.weight_kg,
                reps: set.reps,
                createdAt: set.created_at ?? session.started_at,
                exercise: exModel
            )
            exModel.sets.append(setModel)
        }

        if (newSession.detailText?.isEmpty ?? true) && newSession.totalSets > 0 {
            let detail = SessionDetailTextBuilder.build(session: newSession)
            if detail.isEmpty == false {
                newSession.detailText = detail
            }
        }

        if modelContext.hasChanges {
            try? modelContext.save()
        }
    }

    func recentSessions(limit: Int) -> [WorkoutSession] {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        descriptor.fetchLimit = limit * 2
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        return fetched
            .filter { $0.totalSets > 0 && $0.endedAt != nil && $0.isHidden == false && $0.deletedAt == nil }
            .sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
            .prefix(limit)
            .map { $0 }
    }

    func sessions(on day: Date) -> [WorkoutSession] {
        let window = dayInterval(for: day)
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        return fetched.filter { session in
            guard session.totalSets > 0, session.isHidden == false, let ended = session.endedAt else { return false }
            return ended >= window.start && ended < window.end
        }
    }

    func activeDays(in month: Date) -> Set<Date> {
        let interval = monthInterval(containing: month)
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        let fetched = (try? modelContext.fetch(descriptor)) ?? []
        let normalized = fetched.compactMap { session -> Date? in
            guard session.totalSets > 0, let ended = session.endedAt else { return nil }
            guard ended >= interval.start && ended < interval.end else { return nil }
            return startOfDay(ended)
        }
        return Set(normalized)
    }

    /// VISUAL TWEAK: Change volume calculation rules here if needed.
    private func computeTotals(for session: WorkoutSession) -> (sets: Int, reps: Int, volumeKg: Double, volumeValue: Double) {
        let sessionID = session.id
        let fetchedExercises = (try? modelContext.fetch(FetchDescriptor<ExerciseLog>())) ?? []
        // Fetch from context to ensure we count persisted exercises even if the session reference is stale.
        let exercisesForSession = fetchedExercises.filter { $0.session?.id == sessionID }
        let sourceExercises = exercisesForSession.isEmpty ? session.exercises : exercisesForSession

        var totalSets = 0
        var totalReps = 0
        var volumeKg: Double = 0
        var volumeValue: Double = 0
        let sessionUnit = session.weightUnit

        for exercise in sourceExercises {
            for set in exercise.sets where set.deletedAt == nil {
                totalSets += 1
                totalReps += set.reps
                if let weightKg = set.weightKg {
                    volumeKg += weightKg * Double(set.reps)
                }
                // Use entered weight snapshot if available to preserve original unit totals.
                let entered = set.enteredWeight
                let enteredUnit = set.enteredUnit
                if let entered, entered > 0 {
                    let valueInSessionUnit: Double
                    if enteredUnit == sessionUnit {
                        valueInSessionUnit = entered
                    } else if enteredUnit == .kg && sessionUnit == .lb {
                        valueInSessionUnit = entered * WorkoutSessionFormatter.kgToLb
                    } else if enteredUnit == .lb && sessionUnit == .kg {
                        valueInSessionUnit = entered / WorkoutSessionFormatter.kgToLb
                    } else {
                        valueInSessionUnit = entered
                    }
                    volumeValue += valueInSessionUnit * Double(set.reps)
                } else if let weightKg = set.weightKg {
                    // Fallback: convert canonical kg to session unit if needed.
                    let converted = sessionUnit == .lb ? weightKg * WorkoutSessionFormatter.kgToLb : weightKg
                    volumeValue += converted * Double(set.reps)
                }
            }
        }

        return (totalSets, totalReps, volumeKg, volumeValue)
    }

    private func dayInterval(for date: Date) -> (start: Date, end: Date) {
        let start = startOfDay(date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return (start, end)
    }

    private func monthInterval(containing date: Date) -> (start: Date, end: Date) {
        let comps = calendar.dateComponents([.year, .month], from: date)
        let start = calendar.date(from: comps) ?? date
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        return (start, end)
    }

    private func startOfDay(_ date: Date) -> Date {
        calendar.startOfDay(for: date)
    }

    private func existingActiveSession(routineId: UUID?, routineTitle: String) -> WorkoutSession? {
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        return sessions.first { session in
            guard session.endedAt == nil else { return false }
            if let rid = routineId {
                return session.routineId == rid
            } else {
                return session.routineId == nil && session.routineTitle == routineTitle
            }
        }
    }

    /// Repairs sessions that have logged sets but zero totals (backfill).
    func repairZeroTotalSessionsIfNeeded() {
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        var repaired = 0
        var detailBackfilled = 0
        for session in sessions {
            let totals = computeTotals(for: session)
            if session.endedAt != nil && totals.sets > 0 && session.totalSets == 0 {
                session.totalSets = totals.sets
                session.totalReps = totals.reps
                session.volumeKg = totals.volumeKg
                session.volumeValue = totals.volumeValue
                repaired += 1
            }
            if session.endedAt != nil && totals.sets > 0 && (session.detailText?.isEmpty ?? true) {
                let detail = SessionDetailTextBuilder.build(session: session)
                if detail.isEmpty == false {
                    session.detailText = detail
                    detailBackfilled += 1
                }
            }
        }
        if repaired > 0 || detailBackfilled > 0 {
            saveContext(reason: "repairZeroTotalSessionsIfNeeded")
            #if DEBUG
            print("[HISTORY] repaired \(repaired) sessions with missing totals, backfilled detail_text=\(detailBackfilled)")
            #endif
        }
    }

    private func resolvedSession(for id: UUID) -> WorkoutSession? {
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        return sessions.first { $0.id == id }
    }

    /// Fetches a session by ID from SwiftData, returning a fresh reference.
    /// Use this to refresh stale session objects after backgrounding.
    func fetchSession(by id: UUID) -> WorkoutSession? {
        let descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        return sessions.first { $0.id == id }
    }

    // MARK: - History Fetching for SetEntrySheet

    /// Fetches sets from the most recent completed session for an exercise.
    /// Used for "Last Session" prefill in SetEntrySheet.
    func fetchLastSessionSets(
        exerciseName: String,
        excludingSessionId: UUID?,
        limit: Int = 6
    ) -> (sets: [SetLog], sessionDate: Date?) {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 50
        let sessions = (try? modelContext.fetch(descriptor)) ?? []

        for session in sessions {
            guard session.id != excludingSessionId else { continue }
            guard session.isHidden == false else { continue }
            guard session.endedAt != nil else { continue }
            guard session.totalSets > 0 else { continue }

            if let exerciseLog = session.exercises.first(where: {
                $0.name.lowercased() == exerciseName.lowercased()
            }) {
                let sets = exerciseLog.sets
                    .sorted { $0.createdAt < $1.createdAt }
                    .prefix(limit)
                return (Array(sets), session.endedAt)
            }
        }
        return ([], nil)
    }

    /// Fetches the highest-volume set from the last 4 weeks for an exercise.
    /// Used for "Best Recent" quick-fill in SetEntrySheet.
    func fetchBestRecentSet(
        exerciseName: String,
        excludingSessionId: UUID?
    ) -> SetLog? {
        let fourWeeksAgo = Calendar.current.date(byAdding: .weekOfYear, value: -4, to: Date()) ?? Date()

        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []

        var bestSet: SetLog?
        var bestVolume: Double = 0

        for session in sessions {
            guard session.id != excludingSessionId else { continue }
            guard session.isHidden == false else { continue }
            guard let ended = session.endedAt, ended >= fourWeeksAgo else { continue }
            guard session.totalSets > 0 else { continue }

            if let exerciseLog = session.exercises.first(where: {
                $0.name.lowercased() == exerciseName.lowercased()
            }) {
                for set in exerciseLog.sets {
                    let volume = (set.weightKg ?? 0) * Double(set.reps)
                    if volume > bestVolume {
                        bestVolume = volume
                        bestSet = set
                    }
                }
            }
        }
        return bestSet
    }

    /// Fetches working sets from the last 8 weeks for an exercise (for auto-detect tag heuristics).
    func fetchHistoricalWorkingSets(
        exerciseName: String,
        excludingSessionId: UUID?,
        weeksBack: Int = 8
    ) -> [SetLog] {
        let cutoff = Calendar.current.date(byAdding: .weekOfYear, value: -weeksBack, to: Date()) ?? Date()

        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []

        var workingSets: [SetLog] = []

        for session in sessions {
            guard session.id != excludingSessionId else { continue }
            guard session.isHidden == false else { continue }
            guard let ended = session.endedAt, ended >= cutoff else { continue }
            guard session.totalSets > 0 else { continue }

            if let exerciseLog = session.exercises.first(where: {
                $0.name.lowercased() == exerciseName.lowercased()
            }) {
                let working = exerciseLog.sets.filter { $0.tag == "S" }
                workingSets.append(contentsOf: working)
            }
        }
        return workingSets
    }

    /// Fetches the best weight achieved at 5+ reps for an exercise (for PR detection).
    func fetchBestWeightAt5PlusReps(
        exerciseName: String,
        excludingSessionId: UUID?
    ) -> Double? {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []

        var bestWeight: Double = 0

        for session in sessions {
            guard session.id != excludingSessionId else { continue }
            guard session.isHidden == false else { continue }
            guard session.endedAt != nil else { continue }
            guard session.totalSets > 0 else { continue }

            if let exerciseLog = session.exercises.first(where: {
                $0.name.lowercased() == exerciseName.lowercased()
            }) {
                for set in exerciseLog.sets where set.reps >= 5 && set.tag == "S" {
                    if let weight = set.weightKg, weight > bestWeight {
                        bestWeight = weight
                    }
                }
            }
        }
        return bestWeight > 0 ? bestWeight : nil
    }

    /// Fetches the best volume (weight × reps) for an exercise (for PR detection).
    func fetchBestVolume(
        exerciseName: String,
        excludingSessionId: UUID?
    ) -> Double? {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        let sessions = (try? modelContext.fetch(descriptor)) ?? []

        var bestVolume: Double = 0

        for session in sessions {
            guard session.id != excludingSessionId else { continue }
            guard session.isHidden == false else { continue }
            guard session.endedAt != nil else { continue }
            guard session.totalSets > 0 else { continue }

            if let exerciseLog = session.exercises.first(where: {
                $0.name.lowercased() == exerciseName.lowercased()
            }) {
                for set in exerciseLog.sets where set.tag == "S" {
                    if let weight = set.weightKg {
                        let volume = weight * Double(set.reps)
                        if volume > bestVolume {
                            bestVolume = volume
                        }
                    }
                }
            }
        }
        return bestVolume > 0 ? bestVolume : nil
    }

    func flush() {
        guard modelContext.hasChanges else { return }
        do {
            try modelContext.save()
            #if DEBUG
            print("[HISTORY] flush ok")
            #endif
        } catch {
            #if DEBUG
            print("[HISTORY][ERROR] flush failed: \(error)")
            #endif
        }
    }

    #if DEBUG
    func logMostRecentEndedSessionForDebug() {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.endedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 5
        let sessions = (try? modelContext.fetch(descriptor)) ?? []
        if let latest = sessions.first(where: { $0.endedAt != nil && $0.totalSets > 0 }) {
            let endedAt = latest.endedAt?.ISO8601Format() ?? "nil"
            print("[HISTORY] last ended session id=\(latest.id) endedAt=\(endedAt) sets=\(latest.totalSets) reps=\(latest.totalReps) volumeKg=\(String(format: "%.2f", latest.volumeKg))")
        } else {
            print("[HISTORY] no ended sessions found for persistence sanity check")
        }
    }
    #endif

    @discardableResult
    private func saveContext(reason: String) -> Bool {
        guard modelContext.hasChanges else { return true }
        do {
            try modelContext.save()
            return true
        } catch {
            #if DEBUG
            print("[HISTORY][ERROR] save failed (\(reason)): \(error)")
            #endif
            return false
        }
    }

    #if DEBUG
    private func logPersistenceCheck(for id: UUID) {
        var descriptor = FetchDescriptor<WorkoutSession>(
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)]
        )
        descriptor.fetchLimit = 20
        if let match = try? modelContext.fetch(descriptor).first(where: { $0.id == id }) {
            let ended = match.endedAt?.ISO8601Format() ?? "nil"
            print("[HISTORY] verify session id=\(match.id) endedAt=\(ended) sets=\(match.totalSets) reps=\(match.totalReps) volumeKg=\(String(format: "%.2f", match.volumeKg))")
        } else {
            print("[HISTORY][ERROR] verify failed: session id=\(id) not found after save")
        }
    }
    #endif
}
