import Foundation

/// What is normal for this athlete, from one kind of value and one device.
struct Baseline: Equatable, Sendable {
    static let windows = [14, 28, 60]
    static let minimum = 7

    let center: Double
    /// The usual distance from the center, in the same scale as the comparison.
    let spread: Double
    let count: Int
    let isLogNormal: Bool

    var confidence: Confidence { count >= 28 ? .high : count >= 14 ? .medium : .low }

    /// Uses the days before `day`, so a value is never compared with itself. Nil with fewer than seven days.
    /// Sick and travel days are left out.
    init?(_ vital: DailyVital, before day: Date, window: Int = 28, excluding: Set<Date> = [], calendar: Calendar = .current) {
        let end = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .day, value: -window, to: end) else { return nil }
        let log = vital.vital.isLogNormal
        let values = vital.days
            .filter { $0.day >= start && $0.day < end && !excluding.contains($0.day) && $0.source == vital.primary }
            .map { log ? Foundation.log($0.value) : $0.value }
        guard values.count >= Self.minimum else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(values.count - 1)
        count = values.count
        isLogNormal = log
        center = log ? exp(mean) : mean
        // A run of identical values would turn a tiny change into a huge one.
        spread = max(variance.squareRoot(), log ? 0.05 : abs(mean) * 0.02)
    }

    /// How many usual distances above the center. Negative is below.
    func score(_ value: Double) -> Double {
        guard value > 0 else { return 0 }
        return (isLogNormal ? log(value) - log(center) : value - center) / spread
    }

    /// 0.08 means 8% above.
    func change(_ value: Double) -> Double { center == 0 ? 0 : value / center - 1 }
}
