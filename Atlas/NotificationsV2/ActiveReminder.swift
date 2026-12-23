import Foundation

/// When to remind an athlete that a session is still running. Each session gets one reminder of each kind.
struct ActiveReminder {
    static let id = "active-workout-reminder"
    static let backstopID = "active-workout-backstop-reminder"
    static let delay: TimeInterval = 60 * 60
    /// After this the session is a leftover, and the app asks about it instead.
    static let limit: TimeInterval = 8 * 60 * 60

    private static let backstopKey = "notif.backstopSession"
    var defaults = UserDefaults.standard

    /// Seconds until the reminder, or nil when the system already delivered it.
    static func wait(startedAt: Date, restored: Bool, now: Date = .now) -> TimeInterval? {
        let remaining = startedAt.addingTimeInterval(delay).timeIntervalSince(now)
        // A session can be logged with an earlier start time. It still gets an hour from now.
        guard restored else { return remaining > 60 ? min(remaining, delay) : delay }
        return remaining > 0 ? remaining : nil
    }

    /// Background work runs again and again. Only its first run in this window may alert.
    func takeBackstop(startedAt: Date, now: Date = .now) -> Bool {
        let age = now.timeIntervalSince(startedAt)
        guard age >= Self.delay, age < Self.limit, defaults.object(forKey: Self.backstopKey) as? Date != startedAt else { return false }
        defaults.set(startedAt, forKey: Self.backstopKey)
        return true
    }
}
