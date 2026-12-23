import Foundation
import HealthKit

extension HealthMetrics {
    /// Nil without sleep, heart rate variability or resting heart rate. `readinessScore` then says "on baseline",
    /// which nobody measured.
    var readiness: ReadinessScore? {
        sleepHours == nil && hrvMS == nil && restingHeartRate == nil ? nil : readinessScore
    }

    /// The reasons behind the readiness, in the order the app lists them.
    func signals(averages: (hrv: Double?, rhr: Double?)) -> [RecoverySignal] {
        RecoverySignal.Kind.allCases.map { kind in
            switch kind {
            case .sleep: RecoverySignal(kind: kind, value: sleepHours, average: nil)
            case .hrv: RecoverySignal(kind: kind, value: hrvMS, average: averages.hrv)
            case .restingHeartRate: RecoverySignal(kind: kind, value: restingHeartRate, average: averages.rhr)
            }
        }
    }
}

struct RecoverySignal: Equatable {
    enum Kind: CaseIterable { case sleep, hrv, restingHeartRate }

    enum Standing: Equatable {
        case good, fair, poor
        /// There is a value and nothing to compare it with yet.
        case noAverage
        case missing
    }

    let kind: Kind
    /// Hours, milliseconds or beats per minute.
    let value: Double?
    let average: Double?

    /// 0.08 means 8% above the average. Nil without an average.
    var change: Double? {
        guard let value, let average, average > 0 else { return nil }
        return value / average - 1
    }

    var standing: Standing {
        guard let value else { return .missing }
        switch kind {
        case .sleep:
            return value >= 7 ? .good : value < 5.5 ? .poor : .fair
        case .hrv:
            return change.map { $0 >= 0 ? .good : $0 < -0.15 ? .poor : .fair } ?? .noAverage
        case .restingHeartRate:
            return change.map { $0 <= 0 ? .good : $0 > 0.07 ? .poor : .fair } ?? .noAverage
        }
    }
}

// MARK: - Trends

/// Recovery for any period, each kind of value from one Health query.
/// Health doesn't say whether the athlete refused access, so an empty list means "nothing available".
struct RecoveryTrend {
    var sleep: [(date: Date, value: Double)] = []
    var hrv: [(date: Date, value: Double)] = []
    var restingHeartRate: [(date: Date, value: Double)] = []

    @MainActor
    static func load(in days: DateInterval, health: HealthKitService = .shared) async -> RecoveryTrend {
        async let sleep = health.sleep(in: days)
        async let hrv = health.morningHRV(in: days)
        async let heart = health.restingHeartRate(in: days)
        return await RecoveryTrend(sleep: sleep, hrv: hrv, restingHeartRate: heart)
    }

    static func average(_ values: [(date: Date, value: Double)]) -> Double? {
        values.isEmpty ? nil : values.map(\.value).reduce(0, +) / Double(values.count)
    }
}

/// A Health value with a detail screen.
enum HealthMetricKind: String, CaseIterable, Identifiable {
    case sleep, restingHeartRate, hrv, steps, activeEnergy, bodyMass, vo2Max, respiratoryRate
    var id: Self { self }

    /// Steps and energy add up over a day. The others are single measurements.
    var isTotal: Bool { self == .steps || self == .activeEnergy }

    /// Hours, beats or breaths per minute, milliseconds, steps, kilocalories, kilograms or milliliters per kilogram and minute. Oldest first.
    @MainActor
    func values(for period: HealthKitService.TimePeriod, health: HealthKitService = .shared) async -> [(date: Date, value: Double)] {
        if self == .sleep { return await health.fetchSleepPeriodData(period: period) }
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        let source: (HKQuantityTypeIdentifier, HKUnit) = switch self {
        case .sleep, .restingHeartRate: (.restingHeartRate, perMinute)
        case .hrv: (.heartRateVariabilitySDNN, .secondUnit(with: .milli))
        case .steps: (.stepCount, .count())
        case .activeEnergy: (.activeEnergyBurned, .kilocalorie())
        case .bodyMass: (.bodyMass, .gramUnit(with: .kilo))
        case .vo2Max: (.vo2Max, HKUnit.literUnit(with: .milli).unitDivided(by: .gramUnit(with: .kilo).unitMultiplied(by: .minute())))
        case .respiratoryRate: (.respiratoryRate, perMinute)
        }
        return await health.fetchPeriodData(identifier: source.0, unit: source.1, period: period, isCumulative: isTotal)
    }
}
