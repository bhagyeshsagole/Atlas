import OSLog
@preconcurrency import BackgroundTasks
import Foundation
import UserNotifications

// MARK: - BackgroundTaskService
// BGProcessing is used only as a backstop. Predictable reminders are scheduled
// as local notifications when a workout starts and cancelled when it ends.

final class BackgroundTaskService: @unchecked Sendable {

    static let shared = BackgroundTaskService()

    static let workoutTaskIdentifier = "com.bhagyesh.Atlas.dev.workout-processing"

    private let queue = OperationQueue()

    private var isRegistered = false

    private init() {
        queue.maxConcurrentOperationCount = 1
    }

    func registerBackgroundTasks() {
        guard !isRegistered else { return }
        isRegistered = true
        let registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.workoutTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let self, let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self.handleWorkoutProcessing(task: processingTask)
        }
        if !registered {
            AppLogger.notifications.error("[BackgroundTasks] Could not register \(Self.workoutTaskIdentifier)")
        }
    }

    func scheduleWorkoutProcessing() {
        registerBackgroundTasks()
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.workoutTaskIdentifier)

        let request = BGProcessingTaskRequest(identifier: Self.workoutTaskIdentifier)
        request.requiresNetworkConnectivity = false
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60)

        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            AppLogger.notifications.error("[BackgroundTasks] Could not schedule workout processing: \(error)")
        }
    }

    func cancelWorkoutProcessing() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.workoutTaskIdentifier)
    }

    func scheduleActiveWorkoutReminder(startedAt: Date, restored: Bool = false) {
        guard let timeUntilReminder = ActiveReminder.wait(startedAt: startedAt, restored: restored) else { return }

        let content = UNMutableNotificationContent()
        content.title = "Workout still active"
        content.body = "Don't forget to finish or save your workout."
        content.sound = .default
        content.userInfo = ["type": "active_workout_reminder"]
        content.soften(at: Date(timeIntervalSinceNow: timeUntilReminder))

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: timeUntilReminder, repeats: false)
        let request = UNNotificationRequest(
            identifier: ActiveReminder.id,
            content: content,
            trigger: trigger
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLogger.notifications.error("[BackgroundTasks] Could not schedule active workout reminder: \(error)")
            }
        }
    }

    func cancelActiveWorkoutReminders() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [ActiveReminder.id, ActiveReminder.backstopID]
        )
    }

    private func handleWorkoutProcessing(task: BGProcessingTask) {
        scheduleWorkoutProcessing()

        let operation = BlockOperation()
        operation.addExecutionBlock { [weak self, weak operation] in
            guard let self, operation?.isCancelled == false else { return }
            self.sendBackstopWorkoutReminderIfNeeded()
        }

        task.expirationHandler = {
            operation.cancel()
        }

        operation.completionBlock = { [weak operation] in
            task.setTaskCompleted(success: !(operation?.isCancelled ?? true))
        }

        queue.addOperation(operation)
    }

    private func sendBackstopWorkoutReminderIfNeeded() {
        let drafts = Drafts()
        guard let session = drafts.marker(.climbing) ?? drafts.marker(.workout) else {
            cancelWorkoutProcessing()
            return
        }

        guard ActiveReminder().takeBackstop(startedAt: session.startedAt) else { return }

        let sessionName = session.name
        let content = UNMutableNotificationContent()
        content.title = "Workout still running"
        content.body = "\(sessionName) looks like it is still active."
        content.sound = .default
        content.userInfo = ["type": "active_workout_reminder"]
        content.soften()

        let request = UNNotificationRequest(
            identifier: ActiveReminder.backstopID,
            content: content,
            trigger: nil
        )

        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                AppLogger.notifications.error("[BackgroundTasks] Could not send backstop workout reminder: \(error)")
            }
        }
    }
}
