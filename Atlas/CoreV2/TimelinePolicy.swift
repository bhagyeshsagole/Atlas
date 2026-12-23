import Foundation

/// Widget dates are local calendar boundaries. A day need not contain 86,400 seconds.
struct TimelinePolicy: Sendable {
    let calendar: Calendar

    func rollover(after now: Date) -> Date? {
        calendar.dateInterval(of: .day, for: now)?.end
    }

    func shouldShowToday(generated: Date, now: Date) -> Bool {
        generated <= now && calendar.isDate(generated, inSameDayAs: now)
    }

    func dates(from now: Date) -> [Date] {
        guard let next = rollover(after: now), next > now else { return [now] }
        return [now, next]
    }
}
