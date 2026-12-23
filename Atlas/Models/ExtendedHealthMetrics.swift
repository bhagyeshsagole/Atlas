import Foundation

// MARK: - Extended Health Metrics
// Holds all secondary metric data fetched for the HealthDashboardSheet.

struct ExtendedHealthMetrics {
    // Primary 7-day trends for sparklines (oldest → newest)
    var sleepTrend:   [(date: Date, value: Double)] = []
    var rhrTrend:     [(date: Date, value: Double)] = []
    var hrvTrend:     [(date: Date, value: Double)] = []

    // Secondary metrics — latest single values
    var bodyMassKg:        Double? = nil
    var bodyMassTrend:     [(date: Date, value: Double)] = []   // 30-day
    var vo2Max:            Double? = nil
    var respiratoryRate:   Double? = nil
    var respiratoryTrend:  [(date: Date, value: Double)] = []

    // Daily totals
    var activeCalsTrend:   [(date: Date, value: Double)] = []   // 7-day
    var stepsTrend:        [(date: Date, value: Double)] = []   // 7-day

    // Workout load
    var recentWorkoutCount:   Int    = 0
    var recentTotalActiveCals: Double = 0
}

// MARK: - Trend direction helper

enum TrendDirection {
    case up, down, stable

    /// Favorable direction depends on the metric.
    /// - For HRV and sleep: up is good.
    /// - For RHR: down is good.
    func color(favorableIsUp: Bool) -> MetricTrendColor {
        switch self {
        case .stable: return .neutral
        case .up:     return favorableIsUp ? .good : .bad
        case .down:   return favorableIsUp ? .bad : .good
        }
    }
}

enum MetricTrendColor {
    case good, bad, neutral
}

extension Array where Element == (date: Date, value: Double) {
    /// Compares last value to the mean. Returns direction + % change.
    var trendDirection: TrendDirection {
        guard count >= 2, let last = last?.value else { return .stable }
        let avg = map(\.value).reduce(0, +) / Double(count)
        let pct = avg > 0 ? (last - avg) / avg : 0
        if pct > 0.03  { return .up }
        if pct < -0.03 { return .down }
        return .stable
    }

    var average: Double? {
        guard !isEmpty else { return nil }
        return map(\.value).reduce(0, +) / Double(count)
    }
}
