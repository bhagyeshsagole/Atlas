import OSLog
import Foundation
import UIKit

@MainActor
@Observable
final class ClimbingSessionManager {

    static let shared = ClimbingSessionManager()

    private(set) var activeLogger: ClimbingLoggerService?
    var isSessionPresented: Bool = false

    private let liveActivity = SessionActivity(climbs: true, lifetime: 8 * 3600)
    private var updateTask: Task<Void, Never>?
    private var backgroundObserver: NSObjectProtocol?

    private let drafts: Drafts
    private var account: UUID?
    /// A session from more than 8 hours ago, kept until the athlete resumes or discards it.
    private(set) var staleDraft: Drafts.Climbing?
    /// Set while the saved session can't be read because the device is locked.
    private var unlockObserver: NSObjectProtocol?
    /// A notification or link asked for the session before it was restored.
    private var presentsWhenRestored = false

    init(drafts: Drafts = Drafts()) {
        self.drafts = drafts
        subscribeToBackground()
    }

    var isSessionActive: Bool { activeLogger != nil }

    var elapsedSeconds: Int {
        guard let startedAt = activeLogger?.startedAt else { return 0 }
        return Int(Date().timeIntervalSince(startedAt))
    }

    var elapsedFormatted: String {
        let s = elapsedSeconds
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%02d:%02d", m, sec)
    }

    func startSession() {
        startSession(ClimbingLoggerService())
    }

    func startSession(_ logger: ClimbingLoggerService) {
        // Starting again would replace the climbs already logged. Show the running session.
        guard !isSessionActive, !ActiveSession.resume() else {
            logger.stopTimer()
            resume()
            return
        }
        staleDraft = nil
        activeLogger = logger
        isSessionPresented = true
        logger.startTimer(at: logger.startedAt)
        persist()
        BackgroundTaskService.shared.scheduleActiveWorkoutReminder(startedAt: logger.startedAt)
        BackgroundTaskService.shared.scheduleWorkoutProcessing()
        updateLiveActivity()
        startUpdateTask()
    }

    func minimise() {
        isSessionPresented = false
        persist()
        updateLiveActivity()
    }

    func resume() {
        guard isSessionActive else {
            presentsWhenRestored = account == nil || unlockObserver != nil
            return
        }
        isSessionPresented = true
        updateLiveActivity()
    }

    func climbStateChanged() {
        persist()
        updateLiveActivity()
    }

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
        liveActivity.end()
        activeLogger = nil
        isSessionPresented = false
    }

    func clearPersisted() {
        drafts.remove(.climbing, for: account)
        staleDraft = nil
    }

    func resumeStale() {
        guard let draft = staleDraft else { return }
        staleDraft = nil
        begin(draft)
        isSessionPresented = true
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
        drafts.mark(nil, .climbing)
        stopWaitingForUnlock()
        staleDraft = nil
        presentsWhenRestored = false
        account = nil
    }

    private func subscribeToBackground() {
        backgroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isSessionActive else { return }
                self.persist()
                self.updateLiveActivity()
                BackgroundTaskService.shared.scheduleWorkoutProcessing()
            }
        }
    }

    private func persist() {
        guard let account, let logger = activeLogger else { return }
        drafts.save(Drafts.Climbing(
            name: logger.sessionName, gradeSystem: logger.gradeSystem,
            startedAt: logger.startedAt, climbs: logger.climbs, workoutId: logger.workoutId
        ), for: account)
    }

    private func restore(returning: Bool) {
        guard let account, activeLogger == nil else { return }
        switch drafts.open(Drafts.Climbing.self, for: account, returning: returning) {
        case .missing:
            presentsWhenRestored = false
            liveActivity.end()
        case .unreadable:
            AppLogger.workout.warning("[ClimbingSession] Saved session can't be read until the device is unlocked")
            waitForUnlock(returning: returning)
        case .found(let draft):
            if Date().timeIntervalSince(draft.startedAt) < 8 * 3600 {
                begin(draft)
                isSessionPresented = presentsWhenRestored
            } else {
                staleDraft = draft
            }
            presentsWhenRestored = false
        }
    }

    private func begin(_ draft: Drafts.Climbing) {
        let logger = ClimbingLoggerService(startedAt: draft.startedAt, workoutId: draft.workoutId ?? UUID())
        logger.sessionName = draft.name
        logger.gradeSystem = draft.gradeSystem
        logger.climbs = draft.climbs
        logger.startTimer(at: draft.startedAt)

        activeLogger = logger
        drafts.mark(.init(name: draft.name, startedAt: draft.startedAt), .climbing)
        BackgroundTaskService.shared.scheduleActiveWorkoutReminder(startedAt: draft.startedAt, restored: true)
        BackgroundTaskService.shared.scheduleWorkoutProcessing()
        startUpdateTask()
        updateLiveActivity()
        AppLogger.workout.info("[ClimbingSession] Restored \(logger.climbs.count) climb(s)")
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

    private func updateLiveActivity() {
        guard let logger = activeLogger else { return }
        liveActivity.show(buildContentState(from: logger), name: logger.sessionName, startedAt: logger.startedAt)
    }

    private func buildContentState(from logger: ClimbingLoggerService) -> WorkoutActivityAttributes.ContentState {
        let recent = logger.climbs.suffix(3).reversed().map { climb in
            WorkoutActivityAttributes.ContentState.ClimbRow(
                id: climb.id,
                grade: climb.rawGrade,
                color: climb.routeColor,
                attempts: climb.attempts,
                result: climb.result.rawValue,
                resultLabel: climb.result.displayName
            )
        }

        let last = logger.climbs.last
        return WorkoutActivityAttributes.ContentState(
            activityKind: "climb",
            currentExercise: last?.displayGrade ?? "Ready to climb",
            totalSets: 0,
            totalReps: 0,
            setsCompleted: logger.totalSends,
            totalSetsPlanned: max(logger.climbs.count, 1),
            currentExerciseSets: [],
            exerciseLog: [],
            climbSends: logger.totalSends,
            climbAttempts: logger.totalAttempts,
            climbTop: logger.topGrade,
            climbCurrentGrade: last?.rawGrade,
            climbCurrentColor: last?.routeColor,
            recentClimbs: recent,
            timer: AthleteSession.shared.stores?.climbing.clock?.timer(at: .now),
            colors: Look.shared.colors.rawValue
        )
    }

    private func startUpdateTask() {
        updateTask?.cancel()
        var tickCount = 0
        updateTask = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                updateLiveActivity()
                tickCount += 1
                if tickCount % 3 == 0 { persist() }
            }
        }
    }
}
