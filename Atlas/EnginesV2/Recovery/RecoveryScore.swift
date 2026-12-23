import Foundation

/// How today compares with the athlete's own normal, and why. A training aid, not a medical assessment.
struct RecoveryScore: Equatable, Sendable {
    enum Band: String, Codable, Sendable { case ready, steady, easy, rest }

    struct Driver: Equatable, Sendable {
        enum Kind: String, Sendable { case hrv, restingHeartRate, sleep, load, illness }
        let kind: Kind
        /// From -1, which holds the athlete back, to 1.
        let effect: Double
        let value: Double?
        let usual: Double?
        let source: DataSource?
    }

    let band: Band
    /// In steps of 5, because the inputs don't support more. Nil while the athlete is marked sick.
    let score: Int?
    /// The strongest first.
    let drivers: [Driver]
    let confidence: Confidence
    /// Only one device or only sleep was available.
    let isSingleSource: Bool

    var estimate: Estimate {
        Estimate(confidence: confidence, method: "Sleep, heart rate variability and resting heart rate against your own last 28 days")
    }

    struct Input {
        var vitals: [DailyVital]
        /// Hours the athlete needs, from their goal.
        var sleepNeed = 8.0
        /// Yesterday's load over a usual training day. Nil without four weeks of training.
        var loadRatio: Double?
        var isSick = false
        /// Days that say nothing about the athlete's normal.
        var excluding: Set<Date> = []
    }

    /// HRV and resting heart rate need a baseline. Sleep alone gives a result with low confidence.
    static func assess(_ input: Input, on day: Date, calendar: Calendar = .current) -> ViewState<RecoveryScore> {
        let today = calendar.startOfDay(for: day)
        func value(_ vital: Vital) -> (DailyVital, DailyVital.Day)? {
            input.vitals.first { $0.vital == vital }.flatMap { all in all.days.last { $0.day == today }.map { (all, $0) } }
        }
        var drivers: [Driver] = [], weights: [Double] = [], confidences: [Confidence] = []
        func add(_ kind: Driver.Kind, _ weight: Double, _ effect: Double, _ day: DailyVital.Day?, usual: Double?) {
            drivers.append(Driver(kind: kind, effect: min(max(effect, -1), 1), value: day?.value, usual: usual, source: day?.source))
            weights.append(weight)
        }
        // One kind of variability only. A strap's nightly RMSSD covers more of the night than a watch's SDNN.
        let hrv = [Vital.hrvRMSSD, .hrvSDNN].lazy.compactMap { vital in
            value(vital).flatMap { all, now in Baseline(all, before: today, excluding: input.excluding, calendar: calendar).map { (now, $0, all) } }
        }.first
        if let (now, usual, all) = hrv, now.source == all.primary {
            add(.hrv, 0.4, usual.score(now.value) / 2, now, usual: usual.center)
            confidences.append(usual.confidence)
        }
        if let (all, now) = value(.restingHeartRate), now.source == all.primary,
           let usual = Baseline(all, before: today, excluding: input.excluding, calendar: calendar) {
            add(.restingHeartRate, 0.25, -usual.score(now.value) / 2, now, usual: usual.center)
            confidences.append(usual.confidence)
        }
        if let (_, now) = value(.sleepHours), input.sleepNeed > 0 {
            // Even at 90% of the need, and at the limit when 40% is missing.
            add(.sleep, 0.35, (now.value / input.sleepNeed - 0.9) / 0.3, now, usual: input.sleepNeed)
        }
        if input.isSick {
            drivers.insert(Driver(kind: .illness, effect: -1, value: nil, usual: nil, source: .manual), at: 0)
            return .ready(RecoveryScore(band: .rest, score: nil, drivers: drivers, confidence: .high, isSingleSource: false))
        }
        guard !drivers.isEmpty else {
            let collected = input.vitals.map { vital in vital.days.filter { $0.day < today }.count }.max() ?? 0
            return collected == 0 ? .empty : .insufficientData(daysCollected: min(collected, Baseline.minimum), required: Baseline.minimum)
        }
        if let ratio = input.loadRatio { add(.load, 0.15, (1 - ratio) / 1.5, nil, usual: nil) }

        let total = weights.reduce(0, +)
        let mean = zip(drivers, weights).map { $0.effect * $1 }.reduce(0, +) / total
        let score = Int((min(max(60 + mean * 40, 0), 100) / 5).rounded()) * 5
        // One low value alone is common. Two low values together are a reason to take it easy.
        let low = drivers.filter { $0.effect <= -0.5 && $0.kind != .load }.count
        // A usual morning after enough sleep scores 65.
        let band: Band = score >= 65 && low == 0 ? .ready : low >= 2 || score < 40 ? .easy : .steady
        let measured = Set(drivers.filter { $0.kind != .load }.map(\.kind))
        let confidence: Confidence = measured.count < 2 ? .low : confidences.min() ?? .low
        let result = RecoveryScore(band: band, score: score, drivers: drivers.sorted { abs($0.effect) > abs($1.effect) },
                              confidence: confidence, isSingleSource: measured.count < 2)
        return .estimated(result, result.estimate)
    }
}
