import OSLog
import Foundation
import SwiftUI
import UIKit

// MARK: - WorkoutSessionManager
// App-level singleton that owns the single active workout session.
// Keeps the session in a draft for the signed-in account, so it survives a restart.

@MainActor
@Observable
final class WorkoutSessionManager {

    // MARK: - Shared

    static let shared = WorkoutSessionManager()

    // MARK: - Session State

    /// The live logger — non-nil while a session is in progress.
    private(set) var activeLogger: WorkoutLoggerService? = nil

    /// Whether the ActiveWorkoutView full-screen sheet is currently presented.
    var isWorkoutPresented: Bool = false

    /// Whether a session is active (logger exists and has been started).
    var isSessionActive: Bool { activeLogger != nil }

    private let drafts: Drafts
    private var account: UUID?
    /// A session from more than 4 hours ago. The athlete decides whether to resume it.
    private var staleDraft: Drafts.Workout?
    /// Set while the saved session can't be read because the device is locked.
    private var unlockObserver: NSObjectProtocol?
    /// A notification or link asked for the session before it was restored.
    private var presentsWhenRestored = false

    // MARK: - Live Activity

    private let liveActivity = SessionActivity(climbs: false, lifetime: 4 * 3600)
    private var updateTask: Task<Void, Never>?
    private var backgroundObserver: NSObjectProtocol?

    // MARK: - Init

    init(drafts: Drafts = Drafts()) {
        self.drafts = drafts
        subscribeToBackground()
    }

    private func subscribeToBackground() {
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Fire-and-forget snapshot save whenever the app goes to background
            Task { @MainActor [weak self] in
                self?.activeLogger?.saveSnapshot()
                if self?.isSessionActive == true {
                    BackgroundTaskService.shared.scheduleWorkoutProcessing()
                }
            }
        }
    }

    // MARK: - Start Session

    /// Called from WorkoutPickerSheet / QuickStartSessionSheet instead of
    /// setting up WorkoutLoggerService locally.
    func startSession(_ logger: WorkoutLoggerService) {
        // Exercises were added to the session that runs already.
        guard logger !== activeLogger else { return resume() }
        // Starting again would replace the sets already logged. Show the running session.
        guard !isSessionActive, !ActiveSession.resume() else {
            logger.stopTimer()
            resume()
            return
        }
        staleDraft = nil
        attach(logger)
        isWorkoutPresented = true
        persist()
        BackgroundTaskService.shared.scheduleActiveWorkoutReminder(startedAt: logger.startedAt)
        BackgroundTaskService.shared.scheduleWorkoutProcessing()
        updateLiveActivity()
        startUpdateTask()
    }

    // MARK: - Minimise (keep alive, hide sheet)

    func minimise() {
        isWorkoutPresented = false
        activeLogger?.saveSnapshot()
    }

    // MARK: - Resume (show sheet again from pill tap)

    func resume() {
        guard isSessionActive else {
            presentsWhenRestored = account == nil || unlockObserver != nil
            return
        }
        isWorkoutPresented = true
    }

    // MARK: - End Session (Finish or Discard)

    func endSession() {
        stop()
        clearPersisted()
    }

    private func stop() {
        updateTask?.cancel()
        updateTask = nil
        BackgroundTaskService.shared.cancelActiveWorkoutReminders()
        BackgroundTaskService.shared.cancelWorkoutProcessing()
        activeLogger?.stopTimer()
        activeLogger?.onSnapshot = nil
        liveActivity.end()
        TimerAlert.rest(nil, exercise: nil)
        activeLogger = nil
        isWorkoutPresented = false
    }

    // MARK: - Elapsed Time (computed from startedAt, not stored timer)

    var elapsedSeconds: Int {
        guard let logger = activeLogger else { return 0 }
        return Int(Date().timeIntervalSince(logger.startedAt))
    }

    var elapsedFormatted: String {
        let s = elapsedSeconds
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%02d:%02d", m, sec)
    }

    // MARK: - Account

    /// Restores this account's session. Another account's session stays in its own file.
    func open(_ account: UUID, returning: Bool) {
        guard self.account != account else { return }
        if self.account != nil { close() }
        self.account = account
        restore(returning: returning)
    }

    /// Hides the session when its account signs out. The draft is there after the next sign-in.
    func close() {
        guard account != nil else { return }
        persist()
        if isSessionActive { stop() }
        drafts.mark(nil, .workout)
        stopWaitingForUnlock()
        staleDraft = nil
        presentsWhenRestored = false
        account = nil
    }

    // MARK: - Persist / Restore

    private func attach(_ logger: WorkoutLoggerService) {
        activeLogger?.onSnapshot = nil
        activeLogger = logger
        logger.onSnapshot = { [weak self] in self?.persist() }
    }

    private func persist() {
        guard let account, let logger = activeLogger else { return }
        guard !logger.isSaved else {
            // Finished work must not come back as an unfinished session.
            clearPersisted()
            return
        }
        drafts.save(Drafts.Workout(
            name: logger.sessionName, type: logger.workoutType, subtype: logger.workoutSubtype,
            templateId: logger.templateId, attachToWorkoutId: logger.attachToWorkoutId,
            entityId: logger.sessionEntityId, startedAt: logger.startedAt, content: logger.snapshot
        ), for: account)
    }

    private func restore(returning: Bool) {
        guard let account, activeLogger == nil else { return }
        switch drafts.open(Drafts.Workout.self, for: account, returning: returning) {
        case .missing:
            presentsWhenRestored = false
            liveActivity.end()
        case .unreadable:
            AppLogger.workout.warning("[WSM] Saved session can't be read until the device is unlocked")
            waitForUnlock(returning: returning)
        case .found(let draft):
            if Date().timeIntervalSince(draft.startedAt) < 4 * 3600 {
                begin(draft)
                // The pill appears and the athlete taps it, unless a link already asked for the session.
                isWorkoutPresented = presentsWhenRestored
            } else {
                staleDraft = draft
            }
            presentsWhenRestored = false
        }
    }

    private func begin(_ draft: Drafts.Workout) {
        let logger = WorkoutLoggerService(
            name: draft.name,
            workoutType: draft.type,
            workoutSubtype: draft.subtype,
            templateId: draft.templateId,
            attachToWorkoutId: draft.attachToWorkoutId,
            sessionEntityId: draft.entityId
        )
        logger.restore(draft.content)
        logger.startTimer(at: draft.startedAt)
        attach(logger)
        drafts.mark(.init(name: draft.name, startedAt: draft.startedAt), .workout)
        BackgroundTaskService.shared.scheduleActiveWorkoutReminder(startedAt: draft.startedAt, restored: true)
        BackgroundTaskService.shared.scheduleWorkoutProcessing()
        startUpdateTask()
        AppLogger.workout.info("[WSM] Session restored with \(logger.exercises.count) exercise(s)")
    }

    private func waitForUnlock(returning: Bool) {
        guard unlockObserver == nil else { return }
        unlockObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.stopWaitingForUnlock()
                self?.restore(returning: returning)
            }
        }
    }

    private func stopWaitingForUnlock() {
        unlockObserver.map(NotificationCenter.default.removeObserver)
        unlockObserver = nil
    }

    func clearPersisted() {
        drafts.remove(.workout, for: account)
        staleDraft = nil
    }

    // MARK: - Stale Session Info (for recovery prompt)

    var hasStalePersisted: Bool { staleDraft != nil && activeLogger == nil }

    var staleName: String { staleDraft?.name ?? "Workout" }

    /// Restore and resume a stale session (> 4h old) after the user confirms.
    func resumeStalePersisted() {
        guard let draft = staleDraft else { return }
        staleDraft = nil
        begin(draft)
        isWorkoutPresented = true
    }

    // MARK: - Live Activity Lifecycle

    private func updateLiveActivity() {
        guard let logger = activeLogger else { return }
        liveActivity.show(buildContentState(from: logger), name: logger.sessionName, startedAt: logger.startedAt)
    }

    private func buildContentState(from logger: WorkoutLoggerService) -> WorkoutActivityAttributes.ContentState {
        let log = logger.exercises.map { ex in
            let doneSets = ex.sets.filter { $0.hasData }
            let reps = doneSets.compactMap { $0.reps }.reduce(0, +)
            let weights = doneSets.compactMap { $0.weightLb }
            let avgWeight = weights.isEmpty ? nil : weights.reduce(0, +) / Double(weights.count)
            return WorkoutActivityAttributes.ContentState.ExerciseLogEntry(
                exerciseName: ex.exercise.name,
                sets: doneSets.count,
                reps: reps,
                avgWeightLb: avgWeight
            )
        }

        // Exercise-based progress: how many exercises have at least one logged set
        let exercisesStarted = logger.exercises.filter { ex in ex.sets.contains { $0.hasData } }.count
        let totalExercises = logger.exercises.count

        // Current exercise: the one the user is currently viewing (tracked via currentExerciseIndex)
        let clampedIndex = min(logger.currentExerciseIndex, max(0, logger.exercises.count - 1))
        let currentEx = logger.exercises.isEmpty ? nil : logger.exercises[clampedIndex]

        let currentSetRows = (currentEx?.sets ?? []).enumerated().map { i, s in
            WorkoutActivityAttributes.ContentState.SetRow(
                setNumber: i + 1,
                weightLb: s.weightLb,
                reps: s.reps,
                isDone: s.hasData
            )
        }

        let totalSets = log.reduce(0) { $0 + $1.sets }
        return WorkoutActivityAttributes.ContentState(
            activityKind: logger.isPlainRun ? "run" : "workout",
            currentExercise: currentEx?.exercise.name ?? "",
            totalSets: totalSets,
            totalReps: log.reduce(0) { $0 + $1.reps },
            setsCompleted: exercisesStarted,
            totalSetsPlanned: totalExercises,
            currentExerciseSets: currentSetRows,
            exerciseLog: log,
            timer: logger.activeRest.map { SessionTimer(kind: .rest, startedAt: $0.startedAt, endsAt: $0.endsAt) },
            colors: Look.shared.colors.rawValue,
            usesKilograms: AthleteSession.shared.stores?.strength.unit == .kg
        )
    }

    /// The buttons on the Lock Screen. Nil ends the rest.
    func changeRest(by seconds: Int?) {
        guard let logger = activeLogger, logger.activeRest != nil else { return }
        if let seconds { logger.adjustRest(by: seconds) } else { logger.skipRest() }
        updateLiveActivity()
    }

    private func startUpdateTask() {
        updateTask?.cancel()
        var tickCount = 0
        updateTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                updateLiveActivity()
                tickCount += 1
                if tickCount % 15 == 0 {
                    // Every 30 seconds: persist snapshot to catch in-place text edits
                    activeLogger?.saveSnapshot()
                }
            }
        }
    }
}
