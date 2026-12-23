#if DEBUG
import Foundation
import UserNotifications

@MainActor
enum DebugNotificationKind: String, CaseIterable, Identifiable {
    case morning = "Morning recovery"
    case evening = "Evening nutrition"
    case postWorkout = "Post-workout"
    case friendWorkout = "Friend workout"
    case friendMeal = "Friend meal"
    case friendRequest = "Friend request"
    case coachMessage = "Coach message"

    var id: String { rawValue }
}

@MainActor
enum DebugActions {
    static let userDefaultsKeys = [
        "home.templateGroupIds",
        "home.templateGroupId",
        "notif.morningEnabled",
        "notif.eveningEnabled",
        "notif.postWorkoutEnabled",
        "notif.permissionAsked",
        "notif.morningHour",
        "notif.morningMinute",
        "notif.eveningHour",
        "notif.eveningMinute",
        "notif.lastMealLoggedDay",
        "socialNotif.friendWorkoutsEnabled",
        "socialNotif.friendMealsEnabled",
        "socialNotif.friendRequestsEnabled"
    ]

    static func clearAtlasDefaults() {
        userDefaultsKeys.forEach(UserDefaults.standard.removeObject(forKey:))
    }

    static func refreshWidget(userId: UUID) async {
        await WidgetSnapshotBuilder.shared.refresh(userId: userId)
    }

    static func reindexSpotlight(userId: UUID) async {
        await AtlasSpotlightIndexer.shared.reindexAll(userId: userId)
    }

    static func trigger(_ kind: DebugNotificationKind) async throws {
        let content = UNMutableNotificationContent()
        content.sound = .default

        switch kind {
        case .morning:
            content.title = "Good morning"
            content.body = "Debug: recovery metrics are ready."
            content.userInfo = ["type": "morning-checkin"]
        case .evening:
            content.title = "Log today's nutrition"
            content.body = "Debug: add a meal to keep your day on track."
            content.categoryIdentifier = "nutrition-reminder"
            content.userInfo = ["type": "evening-nutrition"]
        case .postWorkout:
            content.title = "Workout complete"
            content.body = "Debug: add exercises and sets to this workout."
            content.categoryIdentifier = "post-workout"
            content.userInfo = ["type": "post-workout", "workoutStartDate": Date().timeIntervalSince1970]
        case .friendWorkout:
            content.title = "Alex finished a workout"
            content.body = "Debug: open the friend's workout."
            content.userInfo = ["type": "friend-workout", "friendId": "debug-friend", "workoutId": "debug-workout"]
        case .friendMeal:
            content.title = "Alex logged a meal"
            content.body = "Debug: open the friend's nutrition."
            content.userInfo = ["type": "friend-meal", "friendId": "debug-friend"]
        case .friendRequest:
            content.title = "New friend request"
            content.body = "Debug: review your pending request."
            content.userInfo = ["type": "friend-request"]
        case .coachMessage:
            content.title = "New coach message"
            content.body = "Debug: open coach messages."
            content.userInfo = ["type": "coach-message"]
        }

        let request = UNNotificationRequest(
            identifier: "debug-\(kind.id)-\(UUID().uuidString)",
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        try await UNUserNotificationCenter.current().add(request)
    }
}
#endif
