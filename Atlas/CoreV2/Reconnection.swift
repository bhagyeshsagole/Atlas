import Foundation

/// Spots the moment a live connection returns. Realtime does not repeat what was sent during the gap.
/// Create it once the connection is up.
struct Reconnection {
    private var dropped = false

    /// True once each time the connection comes back after a drop.
    mutating func returned(connected: Bool) -> Bool {
        defer { dropped = !connected }
        return connected && dropped
    }
}
