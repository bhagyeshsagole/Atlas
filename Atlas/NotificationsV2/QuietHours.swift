import Foundation
import UserNotifications

/// A period of the athlete's local day when Atlas doesn't light up or make a sound. Off until they choose one.
/// This covers alerts made on this device. A push from the server is delivered by the system.
struct QuietHours: Codable, Equatable, Sendable {
    /// Minutes after midnight. An end before the start is on the next day.
    var start: Int
    var end: Int

    private static let key = "notif.quietHours"

    static func saved(in defaults: UserDefaults = .standard) -> QuietHours? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(QuietHours.self, from: $0) }
    }

    static func save(_ hours: QuietHours?, in defaults: UserDefaults = .standard) {
        defaults.set(hours.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    /// The start is silent and the end is not. Equal times mean none.
    func contains(hour: Int, minute: Int) -> Bool {
        let time = hour * 60 + minute
        return start <= end ? (start..<end).contains(time) : time >= start || time < end
    }

    func contains(_ date: Date, calendar: Calendar = .current) -> Bool {
        let time = calendar.dateComponents([.hour, .minute], from: date)
        return contains(hour: time.hour ?? 0, minute: time.minute ?? 0)
    }

    /// Moves a daily time to the end of silent hours.
    func deferred(hour: Int, minute: Int) -> (hour: Int, minute: Int) {
        contains(hour: hour, minute: minute) ? (end / 60, end % 60) : (hour, minute)
    }
}

extension UNMutableNotificationContent {
    /// Leaves the alert in Notification Center without a sound or a lit screen.
    func soften(at date: Date = .now, for hours: QuietHours? = .saved()) {
        guard hours?.contains(date) == true else { return }
        sound = nil
        interruptionLevel = .passive
    }
}
