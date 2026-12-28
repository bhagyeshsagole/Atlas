import OSLog
import Foundation
import Supabase
import HealthKit
import AppIntents

// MARK: - SessionSnapshot
// Codable snapshot of all exercises + sets for crash/background recovery.

struct SessionSnapshot: Codable {
    struct ExerciseEntry: Codable {
        let id: UUID
        let exercise: Exercise
        var sets: [SetEntry]
        var note: String
        /// Missing in drafts from earlier versions.
        var target: SetTarget?
    }
    struct SetEntry: Codable {
        let id: UUID
        var weightText: String
        var repsText: String
        var isWarmup: Bool
        var isEachHand: Bool
    }
    var exercises: [ExerciseEntry]
    var currentExerciseIndex: Int
    var addedExerciseIds: [UUID]?
    /// Missing in drafts from earlier versions.
    var rest: RestInterval?
    var holds: [UUID: HoldTimer]?
}

// MARK: - LoggedSet
// In-memory set row during an active workout session.

struct LoggedSet: Identifiable {
    let id: UUID
    var weightText: String    // raw text from the field
    var repsText: String
    var isWarmup: Bool
    var isEachHand: Bool

    var weightLb: Double? { TypedNumber.value(weightText) }
    var reps: Int?        { Int(repsText.trimmingCharacters(in: .whitespaces)) }
    var hasData: Bool     { weightLb != nil || reps != nil }
    var volumeWeightLb: Double? {
        guard let lb = weightLb else { return nil }
        return isEachHand ? (lb * 2.0) : lb
    }

    static func empty() -> LoggedSet {
        LoggedSet(id: UUID(), weightText: "", repsText: "", isWarmup: false, isEachHand: false)
    }
}

// MARK: - LoggedExercise
// One exercise block (with multiple sets) during an active workout.

@Observable
final class LoggedExercise: Identifiable {
    let id: UUID
    let exercise: Exercise
    var sets: [LoggedSet]
    var isExpanded: Bool
    var note: String = ""   // in-memory note for this session (shown in summary)
    /// What the routine plans. It is never counted as done.
    var target: SetTarget?

    init(exercise: Exercise, prefillSets: [LoggedSet]) {
        self.id = UUID()
        self.exercise = exercise
        self.sets = prefillSets
        self.isExpanded = true
    }
}

// MARK: - WorkoutLoggerService
// @Observable state machine for one active workout session.
// Lives only for the duration of the session sheet — recreated on each new workout.

@MainActor
@Observable
final class WorkoutLoggerService {

    struct CachedSessionTip {
        let text: String
        let isPositive: Bool
    }

    // MARK: - Session Identity

    var sessionName: String
    var workoutType: String      // "lift" | "run" | "other"
    var workoutSubtype: String?
    var templateId: UUID?
    var attachToWorkoutId: UUID?   // non-nil when "Add Context" mode
    let sessionEntityId: UUID
    var entityIdentifier: UUID { savedWorkoutId ?? attachToWorkoutId ?? sessionEntityId }

    // MARK: - Exercises

    var exercises: [LoggedExercise] = []
    var currentExerciseIndex: Int = 0
    var addedExercises: [Exercise] = []
    var pendingTemplateExercise: Exercise? = nil

    /// Use `activeRest` to show it.
    var rest: RestInterval? {
        didSet { if rest != oldValue { TimerAlert.rest(rest, exercise: exercises.indices.contains(currentExerciseIndex) ? exercises[currentExerciseIndex].exercise.name : nil) } }
    }
    /// The stretch timers by set. Use `hold(for:)`, which also knows the sets that weren't started.
    var holds: [UUID: HoldTimer] = [:]
    /// Set once the workout was saved and counted.
    @ObservationIgnored var finished: Finished?

    // MARK: - Timer

    var startedAt: Date = Date()
    var elapsedSeconds: Int = 0
    private var timerTask: Task<Void, Never>? = nil
    private var timerStartedAt: Date = Date()

    // MARK: - UI State

    var isSaving: Bool = false
    var prHits: [UUID: Double] = [:]  // exerciseId → best PR weight hit this session
    var lastSessionCache: [UUID: String] = [:]
    var sessionTipCache: [UUID: CachedSessionTip] = [:]
    var loadedHistoryExerciseIds: Set<UUID> = []
    let scorecardService = WorkoutScorecardService()

    let supabase: SupabaseClient
    private var savedWorkoutId: UUID?

    enum SaveError: LocalizedError {
        case alreadyInProgress

        var errorDescription: String? {
            switch self {
            case .alreadyInProgress:
                return "Workout save is already in progress."
            }
        }
    }

    // MARK: - Init

    init(
        name: String,
        workoutType: String,
        workoutSubtype: String? = nil,
        templateId: UUID? = nil,
        attachToWorkoutId: UUID? = nil,
        sessionEntityId: UUID = UUID(),
        supabase: SupabaseClient = SupabaseService.shared.client
    ) {
        self.supabase = supabase
        self.sessionName = name
        self.workoutType = workoutType
        self.workoutSubtype = workoutSubtype
        self.templateId = templateId
        self.attachToWorkoutId = attachToWorkoutId
        self.sessionEntityId = sessionEntityId
    }

    // MARK: - Timer

    func startTimer(at date: Date? = nil) {
        let origin = date ?? Date()
        startedAt = origin
        timerTask?.cancel()
        // Anchor to the original start so elapsed seconds count correctly after restore
        timerStartedAt = origin
        elapsedSeconds = Int(Date().timeIntervalSince(origin))
        timerTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                elapsedSeconds = Int(Date().timeIntervalSince(timerStartedAt))
            }
        }
    }

    func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    // MARK: - Snapshot Persistence

    /// Written by versions that did not record the account. `Drafts` moves it.
    nonisolated static let snapshotKey = "wsm_session_snapshot"

    /// The session manager writes the draft. Set only while this session is active.
    @ObservationIgnored var onSnapshot: (() -> Void)?
    var isSaved: Bool { savedWorkoutId != nil }

    /// A run without exercises, which has its own page.
    var isPlainRun: Bool { workoutType == "run" && exercises.isEmpty && templateId == nil && attachToWorkoutId == nil }

    /// The session is in the log of this device, and the queue sends it.
    func markSaved(seconds: Int) {
        stopTimer()
        elapsedSeconds = seconds
        savedWorkoutId = sessionEntityId
        saveSnapshot()
    }

    func saveSnapshot() { onSnapshot?() }

    var snapshot: SessionSnapshot {
        let entries = exercises.map { ex in
            SessionSnapshot.ExerciseEntry(
                id: ex.id,
                exercise: ex.exercise,
                sets: ex.sets.map { s in
                    SessionSnapshot.SetEntry(
                        id: s.id,
                        weightText: s.weightText,
                        repsText: s.repsText,
                        isWarmup: s.isWarmup,
                        isEachHand: s.isEachHand
                    )
                },
                note: ex.note,
                target: ex.target
            )
        }
        return SessionSnapshot(
            exercises: entries,
            currentExerciseIndex: currentExerciseIndex,
            addedExerciseIds: addedExercises.map(\.id),
            rest: activeRest,
            holds: holds.isEmpty ? nil : holds
        )
    }

    func restore(_ snapshot: SessionSnapshot) {
        exercises = snapshot.exercises.map { entry in
            let sets = entry.sets.map { s in
                LoggedSet(id: s.id, weightText: s.weightText, repsText: s.repsText,
                          isWarmup: s.isWarmup, isEachHand: s.isEachHand)
            }
            let ex = LoggedExercise(exercise: entry.exercise, prefillSets: sets)
            ex.note = entry.note
            ex.target = entry.target
            return ex
        }
        currentExerciseIndex = max(0, min(snapshot.currentExerciseIndex, max(0, exercises.count - 1)))
        let addedIds = Set(snapshot.addedExerciseIds ?? [])
        addedExercises = exercises.map(\.exercise).filter { addedIds.contains($0.id) }
        pendingTemplateExercise = templateId == nil ? nil : addedExercises.last
        rest = snapshot.rest
        holds = snapshot.holds ?? [:]
    }

    static func clearSnapshot() {
        ProtectedFileStore.remove(key: snapshotKey)
    }

    var elapsedFormatted: String {
        let h = elapsedSeconds / 3600
        let m = (elapsedSeconds % 3600) / 60
        let s = elapsedSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    // MARK: - Load Template Exercises with Pre-fill

    func loadTemplateExercises(templateId: UUID, userId: UUID) async {
        guard let detail = await ExerciseService.shared.loadTemplateDetail(templateId: templateId) else { return }
        // Start each exercise empty — sets section begins blank, Last Session card shows history
        let orderedIds = detail.exercises.map { $0.exercise.id }
        let targets = RoutineTargets.load(for: userId)[templateId]
        let loggedExercises = detail.exercises.map { pair in
            let logged = LoggedExercise(exercise: pair.exercise, prefillSets: [])
            logged.target = targets[pair.exercise.id] ?? (workoutType == "lift" ? SetTarget(sets: pair.templateExercise.default_sets) : nil)
            return logged
        }
        exercises = loggedExercises.sorted {
            (orderedIds.firstIndex(of: $0.exercise.id) ?? 99) < (orderedIds.firstIndex(of: $1.exercise.id) ?? 99)
        }
        await prefetchExerciseHistory(userId: userId)
        saveSnapshot()
    }

    // MARK: - Add Exercise (from picker)

    func addExercise(_ exercise: Exercise, userId: UUID) async {
        AppLogger.workout.debug("[Logger] addExercise called: \(exercise.name), id: \(exercise.id)")
        guard !exercises.contains(where: { $0.exercise.id == exercise.id }) else {
            AppLogger.workout.warning("[Logger] addExercise: already present, skipping")
            return
        }
        // Start empty — no pre-fill
        let loggedEx = LoggedExercise(exercise: exercise, prefillSets: [])
        exercises.append(loggedEx)
        if templateId != nil {
            addedExercises.append(exercise)
            pendingTemplateExercise = exercise
        }
        await prefetchExerciseHistory(userId: userId, exerciseIds: [exercise.id])
        saveSnapshot()
        AppLogger.workout.debug("[Logger] exercises count now: \(self.exercises.count)")

    }

    func keepAddedExerciseSessionOnly(_ exercise: Exercise) {
        addedExercises.removeAll { $0.id == exercise.id }
        if pendingTemplateExercise?.id == exercise.id { pendingTemplateExercise = nil }
        saveSnapshot()
    }

    @discardableResult
    func applyAddedExerciseToTemplate(_ exercise: Exercise, userId: UUID) async -> Bool {
        guard let templateId else { return false }
        do {
            try await saveExerciseToTemplate(exercise: exercise, templateId: templateId)
            addedExercises.removeAll { $0.id == exercise.id }
            if pendingTemplateExercise?.id == exercise.id { pendingTemplateExercise = nil }
            saveSnapshot()
            return true
        } catch {
            AppLogger.workout.error("[Logger] template exercise update failed: \(error)")
            ErrorMonitoring.capture(error, feature: "workout", operation: "update_template_exercise")
            return false
        }
    }

    @discardableResult
    func applyAddedExercisesToTemplate(userId: UUID) async -> Bool {
        let pending = addedExercises
        var allSaved = true
        for exercise in pending {
            let saved = await applyAddedExerciseToTemplate(exercise, userId: userId)
            if !saved {
                allSaved = false
            }
        }
        return allSaved
    }

    private func saveExerciseToTemplate(exercise: Exercise, templateId: UUID) async throws {
        struct ExistingRow: Decodable {
            let id: UUID
            let display_order: Int
        }
        struct TemplateExerciseRow: Encodable {
            let id: UUID
            let template_id: UUID
            let exercise_id: UUID
            let display_order: Int
            let default_sets: Int
        }

        let duplicate: [ExistingRow] = try await supabase
            .from("template_exercises")
            .select("id, display_order")
            .eq("template_id", value: templateId.uuidString.lowercased())
            .eq("exercise_id", value: exercise.id.uuidString.lowercased())
            .limit(1)
            .execute()
            .value
        if !duplicate.isEmpty { return }

        let lastRows: [ExistingRow] = try await supabase
            .from("template_exercises")
            .select("id, display_order")
            .eq("template_id", value: templateId.uuidString.lowercased())
            .order("display_order", ascending: false)
            .limit(1)
            .execute()
            .value
        let displayOrder = (lastRows.first?.display_order ?? -1) + 1
        let loggedSetCount = exercises.first { $0.exercise.id == exercise.id }?.sets.count ?? 0
        let row = TemplateExerciseRow(
            id: UUID(),
            template_id: templateId,
            exercise_id: exercise.id,
            display_order: displayOrder,
            default_sets: max(3, loggedSetCount)
        )
        try await supabase
            .from("template_exercises")
            .insert(row)
            .execute()
    }

    // MARK: - Batched exercise history

    /// Recent sessions of each exercise, newest first. The two text caches below show the same data.
    private(set) var history: [UUID: [SetHistory.Session]] = [:]

    func prefetchExerciseHistory(userId: UUID, exerciseIds requestedIds: [UUID]? = nil) async {
        let ids = requestedIds ?? exercises.map(\.exercise.id)
        guard !ids.isEmpty else { return }
        do {
            let found = try await SetHistory(account: userId, client: supabase).sessions(of: ids)
            let prefs = UserPreferences.shared
            for (exercise, sessions) in found {
                history[exercise] = sessions
                lastSessionCache[exercise] = sessions.first.map { latest in
                    latest.sets.map { row in
                        let lb = row.pounds ?? 0
                        let hand = (row.is_each_hand ?? false) ? " (each hand)" : ""
                        return "S\(row.set_number): \(prefs.displayWeight(lb))\(hand) × \(row.reps.map(String.init) ?? "–")"
                    }.joined(separator: "\n")
                } ?? "No previous sets logged."
                sessionTipCache[exercise] = LoadAdvice(sessions).map { advice in
                    switch advice {
                    case .lighter(let pounds):
                        CachedSessionTip(text: "Consider dropping to \(prefs.displayWeightShort(pounds)) and building to 8+ reps", isPositive: false)
                    case .heavier(let last):
                        // The step is 2.5 kg or 5 lb, and weights are in pounds here.
                        CachedSessionTip(text: "Progressing well. Try \(prefs.displayWeightShort(last + (prefs.weightUnit == "kg" ? WeightConversion.lb(fromKg: 2.5) : 5))) next set.", isPositive: true)
                    }
                }
                loadedHistoryExerciseIds.insert(exercise)
            }
        } catch {
            ErrorMonitoring.capture(error, feature: "workout", operation: "prefetch_exercise_history")
            for id in ids {
                lastSessionCache[id] = "Could not load previous data."
                loadedHistoryExerciseIds.insert(id)
            }
        }
    }

    // MARK: - Set Operations

    func addSet(to exerciseId: UUID) {
        guard let ex = exercises.first(where: { $0.id == exerciseId }) else { return }
        // Copy last set's weight as suggestion
        let lastWeight = ex.sets.last?.weightText ?? ""
        ex.sets.append(LoggedSet(
            id: UUID(),
            weightText: lastWeight,
            repsText: "",
            isWarmup: false,
            isEachHand: ex.sets.last?.isEachHand ?? false
        ))
        saveSnapshot()
    }

    func removeSet(from exerciseId: UUID, setId: UUID) {
        guard let ex = exercises.first(where: { $0.id == exerciseId }) else { return }
        ex.sets.removeAll { $0.id == setId }
        saveSnapshot()
    }

    func removeExercise(id: UUID) {
        exercises.removeAll { $0.id == id }
        saveSnapshot()
    }

    // MARK: - Save Workout

    @discardableResult
    func saveWorkout(userId: UUID) async throws -> UUID {
        if let savedWorkoutId { return savedWorkoutId }
        guard !isSaving else { throw SaveError.alreadyInProgress }

        isSaving = true
        defer { isSaving = false }
        ErrorMonitoring.breadcrumb(feature: "workout", operation: "workout_save_started")

        do {
            let endedAt = startedAt.addingTimeInterval(TimeInterval(max(0, elapsedSeconds)))

            // --- 1. If attaching to existing workout, skip creating a new one ---
            let workoutId: UUID
            if let existingId = attachToWorkoutId {
                workoutId = existingId
            } else {
                workoutId = try await insertWorkoutRecord(userId: userId, endedAt: endedAt)
            }

            // --- 2. Insert all sets ---
            try await insertSets(workoutId: workoutId, userId: userId)

            // --- 3. Detect PRs ---
            await detectPRs(workoutId: workoutId, userId: userId)

            // --- 4. Write exercise notes to the workout record (so detail view shows them) ---
            await saveExerciseNotesToWorkout(workoutId: workoutId)

            // --- 5. Try to match a HealthKit strength session (only for new workouts) ---
            if attachToWorkoutId == nil {
                await tryAttachHealthKitSession(workoutId: workoutId, endedAt: endedAt)
            }

            stopTimer()
            savedWorkoutId = workoutId
            saveSnapshot()
            await WidgetSnapshotBuilder.shared.refresh(userId: userId)
            await AtlasSpotlightIndexer.shared.indexWorkout(id: workoutId)
            AtlasShortcuts.updateAppShortcutParameters()
            ErrorMonitoring.breadcrumb(feature: "workout", operation: "workout_save_completed")
            return workoutId
        } catch {
            ErrorMonitoring.capture(error, feature: "workout", operation: "save_workout")
            ErrorMonitoring.breadcrumb(feature: "workout", operation: "workout_save_failed", level: .warning)
            throw error
        }
    }

    /// Collect all non-empty in-memory exercise notes and write them as a
    /// formatted string into the workouts.notes column.
    private func saveExerciseNotesToWorkout(workoutId: UUID) async {
        let lines = exercises.compactMap { ex -> String? in
            let n = ex.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !n.isEmpty else { return nil }
            return "\(ex.exercise.name): \(n)"
        }
        guard !lines.isEmpty else { return }
        let notesText = lines.joined(separator: "\n")

        struct NotesUpdate: Encodable { let notes: String }
        _ = try? await supabase
            .from("workouts")
            .update(NotesUpdate(notes: notesText))
            .eq("id", value: workoutId.uuidString)
            .execute()
    }

    private func insertWorkoutRecord(userId: UUID, endedAt: Date) async throws -> UUID {
        struct WorkoutInsert: Encodable {
            let id: UUID
            let user_id: String
            let workout_type: String
            let workout_subtype: String?
            let title: String?
            let started_at: Date
            let ended_at: Date
            let duration_seconds: Int
        }

        // The session keeps this ID in its draft, so a retry updates the row that an earlier try may have saved.
        let id = sessionEntityId
        let duration = max(0, elapsedSeconds)
        let row = WorkoutInsert(
            id: id,
            user_id: userId.atlasId,
            workout_type: workoutType,
            workout_subtype: workoutSubtype,
            title: sessionName,
            started_at: startedAt,
            ended_at: endedAt,
            duration_seconds: duration
        )
        try await supabase.from("workouts").upsert(row, onConflict: "id").execute()
        return id
    }

    private func insertSets(workoutId: UUID, userId: UUID) async throws {
        struct SetInsert: Encodable {
            let id: UUID
            let workout_id: UUID
            let exercise_id: UUID
            let set_number: Int
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
            let is_warmup: Bool
            let is_each_hand: Bool
            let created_at: Date
        }

        let now = Date()
        var rows: [SetInsert] = []
        for ex in exercises {
            for (idx, set) in ex.sets.enumerated() where set.hasData {
                let lb = set.weightLb
                let kg = lb.map { WeightConversion.kg(fromLb: $0) }
                rows.append(SetInsert(
                    id: set.id,
                    workout_id: workoutId,
                    exercise_id: ex.exercise.id,
                    set_number: idx + 1,
                    weight_lb: lb,
                    weight_kg: kg,
                    reps: set.reps,
                    is_warmup: set.isWarmup,
                    is_each_hand: set.isEachHand,
                    created_at: SetTime.at(rows.count, from: now)
                ))
            }
        }
        // An earlier try may have saved a set that was removed since. A workout from Health keeps the sets it already had.
        if attachToWorkoutId == nil {
            try await supabase.from("workout_sets").delete().eq("workout_id", value: workoutId).execute()
        }
        guard !rows.isEmpty else { return }
        try await supabase.from("workout_sets").upsert(rows, onConflict: "id").execute()
    }

    private func detectPRs(workoutId: UUID, userId: UUID) async {
        do {
            for ex in exercises {
                let sessionBest = ex.sets.compactMap(\.weightLb).max() ?? 0
                guard sessionBest > 0 else { continue }
                // Tolerance absorbs display-unit round-trip rounding (see WeightConversion) so a
                // true tie logged in kg doesn't silently miss the PR banner.
                let prior = try await SetHistory(account: userId, client: supabase)
                    .heaviest(of: ex.exercise.id, besides: workoutId, includingWarmups: true)?.pounds ?? 0
                if sessionBest >= prior - WeightConversion.prToleranceLb {
                    prHits[ex.exercise.id] = sessionBest
                    AppLogger.workout.debug("[Logger] PR hit: \(ex.exercise.name) @ \(sessionBest) lb")
                }
            }
        } catch {
            AppLogger.workout.error("[Logger] detectPRs failed: \(error)")
            ErrorMonitoring.capture(error, feature: "workout", operation: "detect_personal_records")
        }
    }

    private func tryAttachHealthKitSession(workoutId: UUID, endedAt: Date) async {
        guard HealthKitService.shared.isAvailable else { return }

        let searchStart = startedAt.addingTimeInterval(-30 * 60)
        let searchEnd   = endedAt.addingTimeInterval(30 * 60)

        let rawWorkouts = await HealthKitService.shared.fetchRawWorkouts(from: searchStart)
        let strengthSessions = rawWorkouts.filter { hkWorkout in
            let isStrength = [
                HKWorkoutActivityType.traditionalStrengthTraining,
                HKWorkoutActivityType.functionalStrengthTraining,
                HKWorkoutActivityType.highIntensityIntervalTraining
            ].contains(hkWorkout.workoutActivityType)
            return isStrength && hkWorkout.startDate <= searchEnd && hkWorkout.endDate >= searchStart
        }

        guard let bestMatch = strengthSessions.min(by: {
            abs($0.startDate.timeIntervalSince(startedAt)) < abs($1.startDate.timeIntervalSince(startedAt))
        }) else { return }

        struct HKPatch: Encodable {
            let apple_health_id: String
            let calories_burned: Double?
        }

        let calorieType = HKQuantityType(.activeEnergyBurned)
        let calories = bestMatch.statistics(for: calorieType)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        let patch = HKPatch(apple_health_id: bestMatch.uuid.uuidString, calories_burned: calories)

        _ = try? await supabase
            .from("workouts")
            .update(patch)
            .eq("id", value: workoutId.uuidString)
            .execute()

        AppLogger.workout.info("[Logger] Attached HK session \(bestMatch.uuid) to workout \(workoutId)")
    }

    // MARK: - Summary computed values

    var totalSets: Int {
        exercises.reduce(0) { $0 + $1.sets.filter(\.hasData).count }
    }

    var totalVolumeLb: Double {
        exercises.reduce(0.0) { total, ex in
            total + ex.sets.reduce(0.0) { setTotal, s in
                let lb = s.volumeWeightLb ?? 0
                let reps = s.reps ?? 0
                return setTotal + lb * Double(reps)
            }
        }
    }

    // MARK: - Exercise Notes

    // MARK: - Last session weight for pre-fill hint

    func fetchLastSessionWeight(for exerciseId: UUID, userId: UUID) async -> (weightLb: Double, isEachHand: Bool)? {
        let last = try? await SetHistory(account: userId, client: supabase).latest(of: exerciseId)
        return last?.pounds.map { ($0, last?.is_each_hand ?? false) }
    }

    func fetchNote(for exerciseId: UUID, userId: UUID) async -> String? {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "exercise_notes", userId: userIdValue)
        let rows: [Tables.NoteRow]? = try? await supabase
            .from("exercise_notes")
            .select("exercise_id,user_id,note_text")
            .eq("exercise_id", value: exerciseId.uuidString)
            .eq("user_id", value: userIdValue)
            .limit(1)
            .execute()
            .value
        guard let stores = AthleteSession.shared.stores, stores.account == userId else { return rows?.first?.noteText }
        return await stores.sync.note(for: exerciseId, server: rows ?? [])
    }

    func saveNote(for exerciseId: UUID, userId: UUID, text: String) async {
        // The queue keeps the note until the server has it. Without it a failed request lost the note.
        if let stores = AthleteSession.shared.stores, stores.account == userId { return stores.sync.saveNote(text, for: exerciseId) }
        struct NoteUpsert: Encodable {
            let exercise_id: UUID
            let user_id: String
            let note_text: String
        }
        let row = NoteUpsert(exercise_id: exerciseId, user_id: userId.atlasId, note_text: text)
        _ = try? await supabase
            .from("exercise_notes")
            .upsert(row, onConflict: "exercise_id,user_id")
            .execute()
    }
}
