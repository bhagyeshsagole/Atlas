import Foundation

/// Reads the times the database returns, with or without fractions of a second.
enum Timestamp {
    static func date(_ value: String) -> Date? {
        (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(value, strategy: .iso8601))
    }
}
