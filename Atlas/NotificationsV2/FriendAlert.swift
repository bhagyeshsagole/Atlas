import Foundation

/// What counts as news from a friend. notify-friend-activity applies the same age limit.
enum FriendAlert {
    static let age: TimeInterval = 6 * 60 * 60

    /// Imports and edits add old workouts and meals. Those happened too long ago to announce.
    static func isNews(_ happened: String?, now: Date = .now) -> Bool {
        guard let happened else { return true }
        guard let date = Timestamp.date(happened) else { return false }
        return now.timeIntervalSince(date) <= age
    }
}
