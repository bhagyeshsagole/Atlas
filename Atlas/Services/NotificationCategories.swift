import UserNotifications

// MARK: - AtlasNotificationCategory
//
// The registered notification categories and their action buttons. Local
// notifications set `content.categoryIdentifier` to one of these raw values;
// remote pushes get action buttons when the server sets `aps.category` to the
// same value (see the server contract in skillupdates.md T18 / docs/push-notifications.md).
//
// `forPayloadType` maps the `userInfo["type"]` string that both the server
// senders and the in-app Realtime banners use onto its category, so routing and
// action buttons stay consistent across local and remote delivery.

enum AtlasNotificationCategory: String, CaseIterable {
    case nutritionReminder = "nutrition-reminder"
    case postWorkout       = "post-workout"
    case coachMessage      = "coach-message"
    case friendWorkout     = "friend-workout"
    case friendMeal        = "friend-meal"
    case friendRequest     = "friend-request"
    case friendNudge       = "friend-nudge"

    /// Action identifiers surfaced back to the delegate. All are `.foreground`
    /// (they navigate into the app), so the delegate routes them the same way as
    /// a plain tap.
    enum Action {
        static let logMeal      = "LOG_MEAL"
        static let addDetails   = "ADD_DETAILS"
        static let viewMessages = "VIEW_MESSAGES"
        static let viewActivity = "VIEW_ACTIVITY"
        static let viewRequests = "VIEW_REQUESTS"
    }

    private var actions: [UNNotificationAction] {
        switch self {
        case .nutritionReminder:
            return [action(Action.logMeal, "Log a Meal")]
        case .postWorkout:
            return [action(Action.addDetails, "Add Details")]
        case .coachMessage:
            return [action(Action.viewMessages, "View")]
        case .friendWorkout, .friendMeal, .friendNudge:
            return [action(Action.viewActivity, "View")]
        case .friendRequest:
            return [action(Action.viewRequests, "View")]
        }
    }

    private func action(_ id: String, _ title: String) -> UNNotificationAction {
        UNNotificationAction(identifier: id, title: title, options: [.foreground])
    }

    /// Registers every category with its actions. Call once at launch.
    static func registerAll() {
        let categories = Set(allCases.map {
            UNNotificationCategory(
                identifier: $0.rawValue,
                actions: $0.actions,
                intentIdentifiers: [],
                options: []
            )
        })
        UNUserNotificationCenter.current().setNotificationCategories(categories)
    }

    /// Maps a `userInfo["type"]` value to the category that should own it.
    static func forPayloadType(_ type: String) -> AtlasNotificationCategory? {
        switch type {
        case "coach_message":                            return .coachMessage
        case "friend_workout":                           return .friendWorkout
        case "friend_meal":                              return .friendMeal
        case "friend_request", "friend_request_accepted": return .friendRequest
        default:                                         return nil
        }
    }
}
