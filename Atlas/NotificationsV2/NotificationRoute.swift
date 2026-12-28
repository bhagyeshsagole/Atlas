import Foundation
import UserNotifications

/// Decode at the UNUserNotificationCenter boundary before passing anything to the UI actor.
struct NotificationRoute: Equatable, Sendable {
    enum Destination: Equatable, Sendable {
        case today, mealEntry, resume, requests, messages, shares
        case workout(Date?)
        case friendSession(UUID, workout: UUID?)
        case friendMeals(UUID)
        case feature(Route.Feature)
    }

    let destination: Destination
    let eventID: String?
    let owner: UUID?

    init?(requestID: String, payload: [AnyHashable: Any], category: String = "",
          action: String = UNNotificationDefaultActionIdentifier) {
        guard action != UNNotificationDismissActionIdentifier else { return nil }
        if let version = payload["version"] {
            guard let number = version as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue == 1 else { return nil }
            guard let event = payload["eventID"] as? String, !event.isEmpty, event.count <= 128,
                  let raw = payload["accountID"] as? String, let id = UUID(uuidString: raw)
            else { return nil }
            eventID = event
            owner = id
        } else {
            guard payload["accountID"] == nil && payload["eventID"] == nil else { return nil }
            eventID = nil
            owner = nil
        }

        let legacy = Self.kind(for: requestID)
        let supplied = (payload["type"] as? String)?.replacingOccurrences(of: "-", with: "_")
        guard payload["type"] == nil || supplied != nil else { return nil }
        guard let kind = supplied ?? legacy else { return nil }
        if let legacy, let supplied, legacy != supplied { return nil }
        let required: (AtlasNotificationCategory, String)?
        switch kind {
        case "morning_checkin":
            required = nil
            destination = .today
        case "evening_nutrition", "nutrition_reminder":
            required = (.nutritionReminder, AtlasNotificationCategory.Action.logMeal)
            destination = .mealEntry
        case "active_workout_reminder":
            required = nil
            destination = .resume
        case "post_workout":
            required = (.postWorkout, AtlasNotificationCategory.Action.addDetails)
            if let value = payload["workoutStartDate"] {
                guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(),
                      n.doubleValue.isFinite, (0..<253402300800).contains(n.doubleValue) else { return nil }
                destination = .workout(Date(timeIntervalSince1970: n.doubleValue))
            } else {
                destination = .workout(nil)
            }
        case "friend_workout", "friend_meal":
            guard let friend = (payload["friendId"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
            if kind == "friend_workout" {
                required = (.friendWorkout, AtlasNotificationCategory.Action.viewActivity)
                let workout = (payload["workoutId"] as? String).flatMap(UUID.init(uuidString:))
                guard payload["workoutId"] == nil || workout != nil else { return nil }
                destination = .friendSession(friend, workout: workout)
            } else {
                required = (.friendMeal, AtlasNotificationCategory.Action.viewActivity)
                destination = .friendMeals(friend)
            }
        case "friend_request", "friend_request_accepted":
            required = (.friendRequest, AtlasNotificationCategory.Action.viewRequests)
            destination = .requests
        case "coach_message":
            required = (.coachMessage, AtlasNotificationCategory.Action.viewMessages)
            destination = .messages
        case "friend_nudge":
            guard let friend = (payload["friendId"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
            required = (.friendNudge, AtlasNotificationCategory.Action.viewActivity)
            destination = .feature(.friend(friend))
        case "athlete_alert":
            guard owner != nil, let topic = (payload["topic"] as? String).flatMap(AlertPlan.Topic.init(rawValue:)) else { return nil }
            required = nil
            destination = switch topic {
            case .restOver: .resume
            case .hangTimer: .feature(.hangboard)
            case .raceFuel, .raceCountdown: .feature(.season)
            case .coachMessage: .messages
            case .checkIn: .feature(.checkIn)
            case .morningBrief: .today
            case .trainingDay, .loadChange, .bedtime: .feature(.recovery)
            case .projectReset: .feature(.projects)
            case .retest: .feature(.swimTest)
            case .weeklyDigest: .feature(.digest)
            case .friend, .nudge: .feature(.challenges)
            // The ID of the event starts with the goal's.
            case .goalStep, .goalMark: .feature((eventID?.prefix(36)).flatMap { UUID(uuidString: String($0)) }.map(Route.Feature.goal) ?? .goals)
            }
        case "social_share":
            required = nil
            destination = .shares
        default:
            return nil
        }
        guard category.isEmpty || category == required?.0.rawValue,
              action == UNNotificationDefaultActionIdentifier || action == required?.1 else { return nil }
    }

    private static func kind(for id: String) -> String? {
        let mappings = [
            ("morning-checkin", "morning_checkin"), ("evening-nutrition", "evening_nutrition"),
            ("post-workout", "post_workout"), ("friend-workout", "friend_workout"),
            ("friend-meal", "friend_meal"), ("friend-req", "friend_request"),
            ("friend-accepted", "friend_request_accepted"), ("active-workout-reminder", "active_workout_reminder"),
            ("active-workout-backstop-reminder", "active_workout_reminder"),
            ("friend-nudge", "friend_nudge"), ("athlete-alert.", "athlete_alert")
        ]
        return mappings.first { id == $0.0 || id.hasPrefix($0.0 + "-") || $0.0.hasSuffix(".") && id.hasPrefix($0.0) }?.1
    }

    func authorizedDestination(for gate: EntryPolicy) -> Destination? {
        guard case .signedIn(let account) = gate, owner == nil || owner == account else { return nil }
        return destination
    }
}
