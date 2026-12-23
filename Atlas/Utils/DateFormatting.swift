import Foundation

// MARK: - Cached DateFormatter
// Allocating a DateFormatter is expensive (~0.1-1ms). Views were creating one
// per row/computed-property evaluation during body/List rendering. Cache by
// format string so repeated lookups (e.g. every row in a scrolling list)
// reuse the same instance instead of allocating a fresh one each time.
extension DateFormatter {
    @MainActor
    private static var formatCache: [String: DateFormatter] = [:]

    /// A shared, cached `DateFormatter` for a given `dateFormat` string.
    /// Main-actor call sites only (all current usages are in SwiftUI view code).
    @MainActor static func cached(_ format: String) -> DateFormatter {
        if let existing = formatCache[format] { return existing }
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatCache[format] = formatter
        return formatter
    }

    /// Same as `cached(_:)`, but for a formatter that needs an explicit
    /// `timeZone`. The zone's identifier is part of the cache key, so if the
    /// device's time zone changes mid-session (travel, manual change), the
    /// next call misses the stale-zone entry and builds a fresh formatter
    /// instead of silently formatting dates in the old zone.
    /// Main-actor call sites only.
    @MainActor static func cached(_ format: String, timeZone: TimeZone) -> DateFormatter {
        let key = "\(format)|tz:\(timeZone.identifier)"
        if let existing = formatCache[key] { return existing }
        let formatter = DateFormatter()
        formatter.dateFormat = format
        formatter.timeZone = timeZone
        formatCache[key] = formatter
        return formatter
    }

    /// A shared, cached `DateFormatter` for a given dateStyle/timeStyle pair.
    @MainActor static func cached(dateStyle: DateFormatter.Style, timeStyle: DateFormatter.Style = .none) -> DateFormatter {
        let key = "style:\(dateStyle.rawValue):\(timeStyle.rawValue)"
        if let existing = formatCache[key] { return existing }
        let formatter = DateFormatter()
        formatter.dateStyle = dateStyle
        formatter.timeStyle = timeStyle
        formatCache[key] = formatter
        return formatter
    }
}

extension Date {
    /// Returns a string like "3rd May, 2026"
    func ordinalString() -> String {
        let cal = Calendar.current
        let day = cal.component(.day, from: self)
        let suffix: String
        switch day {
        case 11, 12, 13: suffix = "th"
        case _ where day % 10 == 1: suffix = "st"
        case _ where day % 10 == 2: suffix = "nd"
        case _ where day % 10 == 3: suffix = "rd"
        default: suffix = "th"
        }
        let monthFmt = DateFormatter()
        monthFmt.dateFormat = "MMMM, yyyy"
        return "\(day)\(suffix) \(monthFmt.string(from: self))"
    }
}
