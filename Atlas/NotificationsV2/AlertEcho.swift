import Foundation

/// One event can arrive twice, live from the database and again as a push. The first one is shown.
struct AlertEcho {
    static let window: TimeInterval = 10 * 60
    private var shown: [String: Date] = [:]

    /// False when the same event was already on screen.
    mutating func isNew(_ key: String, at now: Date = .now) -> Bool {
        shown = shown.filter { now.timeIntervalSince($0.value) < Self.window }
        guard shown[key] == nil else { return false }
        shown[key] = now
        return true
    }

    /// The website sends friend requests without an identifier, so the sender stands in for it.
    static func key(id: String, payload: [AnyHashable: Any]) -> String {
        if payload["type"] as? String == "friend_request", let sender = payload["fromUserId"] as? String {
            return "friend_request-" + sender.lowercased()
        }
        return id.lowercased()
    }
}
