import Foundation

struct Night: Equatable, Sendable {
    /// The day the athlete woke up.
    let day: Date
    let asleep: DateInterval
    let hours: Double
}

/// Sleep over the last two weeks against the athlete's need.
struct SleepBalance: Equatable, Sendable {
    static let window = 14
    static let required = 5

    /// Hours missed. A long night pays back what is owed, and never builds up credit.
    let debtHours: Double
    let nights: Int
    let missingNights: Int
    /// The usual difference between bedtimes, in minutes. Nil with fewer than five nights.
    let bedtimeSpread: Int?

    var isConsistent: Bool? { bedtimeSpread.map { $0 <= 45 } }

    static func of(_ nights: [Night], need: Double, asOf day: Date, calendar: Calendar = .current) -> ViewState<SleepBalance> {
        let end = calendar.startOfDay(for: day)
        guard need > 0, let start = calendar.date(byAdding: .day, value: 1 - window, to: end) else { return .empty }
        let recent = nights.filter { $0.day >= start && $0.day <= end && $0.hours > 0 }.sorted { $0.day < $1.day }
        guard !recent.isEmpty else { return .empty }
        guard recent.count >= required else { return .insufficientData(daysCollected: recent.count, required: required) }
        // A strap or a typed night can have hours without a time.
        let timed = recent.filter { $0.asleep.duration > 0 }
        let debt = recent.reduce(0) { max(0, $0 + need - $1.hours) }
        return .ready(SleepBalance(debtHours: debt, nights: recent.count, missingNights: window - recent.count,
                                   bedtimeSpread: spread(timed.map(\.asleep.start), calendar: calendar)))
    }

    /// Times around midnight are close together, so they are compared on a circle.
    static func spread(_ times: [Date], calendar: Calendar) -> Int? {
        guard times.count >= required else { return nil }
        let angles = times.map { time in
            Double(calendar.component(.hour, from: time) * 60 + calendar.component(.minute, from: time)) / 1_440 * 2 * .pi
        }
        let x = angles.map(cos).reduce(0, +) / Double(angles.count), y = angles.map(sin).reduce(0, +) / Double(angles.count)
        let length = min(max((x * x + y * y).squareRoot(), 1e-9), 1)
        return Int(((-2 * log(length)).squareRoot() / (2 * .pi) * 1_440).rounded())
    }

    /// When to go to bed. Adds a quarter of what is owed, up to an hour, and fifteen minutes to fall asleep.
    func bedtime(wakingAt wake: Date, need: Double) -> Date {
        wake.addingTimeInterval(-(need * 3_600 + min(debtHours / 4, 1) * 3_600 + 15 * 60))
    }
}
