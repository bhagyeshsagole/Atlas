import Foundation

/// What one day's food log says. A day without entries is unknown. It never counts as zero calories.
struct IntakeDay: Equatable, Sendable {
    let day: Date
    let kcal: Double
    /// The athlete's own answer. Nil when they weren't asked.
    var isComplete: Bool?
}

struct Weighing: Codable, Equatable, Sendable {
    let day: Date
    let kg: Double
}

/// Body weight without the daily swings of water and food.
struct WeightTrend: Equatable, Sendable {
    /// One value for each day since the first weighing. Days between weighings are filled with a straight line.
    let days: [(day: Date, kg: Double)]

    static func == (a: Self, b: Self) -> Bool { a.days.map(\.day) == b.days.map(\.day) && a.days.map(\.kg) == b.days.map(\.kg) }

    init(_ weighings: [Weighing], smoothing: Double = 0.1, calendar: Calendar = .current) {
        let valid = weighings.filter { $0.kg > 20 && $0.kg < 400 }
        let byDay: [Date: [Weighing]] = Dictionary(grouping: valid) { calendar.startOfDay(for: $0.day) }
        let means: [Weighing] = byDay.map { day, found in Weighing(day: day, kg: found.map(\.kg).reduce(0, +) / Double(found.count)) }
        let sorted = means.sorted { $0.day < $1.day }
        guard let first = sorted.first else {
            days = []
            return
        }
        var trend = first.kg
        var result: [(day: Date, kg: Double)] = [(first.day, trend)]
        for (from, to) in zip(sorted, sorted.dropFirst()) {
            let gap = max(1, calendar.dateComponents([.day], from: from.day, to: to.day).day ?? 1)
            for step in 1...gap {
                let share = Double(step) / Double(gap)
                let raw = from.kg + (to.kg - from.kg) * share
                trend += smoothing * (raw - trend)
                result.append((calendar.date(byAdding: .day, value: step, to: from.day) ?? to.day, trend))
            }
        }
        days = result
    }

    var latest: Double? { days.last?.kg }
}

/// The energy an athlete uses in a day, worked out from what they ate and how their weight moved.
struct Expenditure: Equatable, Sendable {
    static let window = 28
    static let requiredDays = 10
    static let requiredWeighings = 6
    /// The usual figure for a kilogram of body weight. It is an average and differs with what is lost or gained.
    static let kcalPerKg = 7_700.0

    let kcal: Double
    let low: Double
    let high: Double
    let completeDays: Int
    /// Days with some food logged that look unfinished. Ask about them. They are left out until the athlete answers.
    let partialDays: [Date]
    let weeklyChangeKg: Double

    static func estimate(intake: [IntakeDay], weighings: [Weighing], asOf now: Date, calendar: Calendar = .current) -> ViewState<Expenditure> {
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -window, to: today) else { return .empty }
        // Today isn't over.
        let logged = intake.filter { $0.day >= start && $0.day < today && $0.kcal > 0 }
        let weights = weighings.filter { $0.day >= start && $0.day <= now }
        guard !logged.isEmpty || !weights.isEmpty else { return .empty }
        let sorted = logged.map(\.kcal).sorted()
        let middle = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let partial = logged.filter { $0.isComplete == false || ($0.isComplete == nil && $0.kcal < middle * 0.5) }
        let complete = logged.filter { day in !partial.contains { $0.day == day.day } }
        guard complete.count >= requiredDays else { return .insufficientData(daysCollected: complete.count, required: requiredDays) }
        guard weights.count >= requiredWeighings else { return .insufficientData(daysCollected: weights.count, required: requiredWeighings) }
        // A line through the weighings. The trend above lags behind by design, which would hide part of the change.
        let points = weights.map { ($0.day.timeIntervalSince(start) / 86_400, $0.kg) }
        let span = (points.map(\.0).max() ?? 0) - (points.map(\.0).min() ?? 0)
        guard span >= 13 else { return .insufficientData(daysCollected: Int(span) + 1, required: 14) }
        let n = Double(points.count), mx = points.map(\.0).reduce(0, +) / n, my = points.map(\.1).reduce(0, +) / n
        let sxx = points.map { pow($0.0 - mx, 2) }.reduce(0, +)
        let slope = points.map { ($0.0 - mx) * ($0.1 - my) }.reduce(0, +) / sxx
        let spread = points.map { pow($0.1 - my - slope * ($0.0 - mx), 2) }.reduce(0, +) / max(1, n - 2)
        let slopeError = (spread / sxx).squareRoot()

        let eaten = complete.map(\.kcal).reduce(0, +) / Double(complete.count)
        let varied = complete.map { pow($0.kcal - eaten, 2) }.reduce(0, +) / Double(complete.count - 1) / Double(complete.count)
        let kcal = eaten - slope * kcalPerKg
        guard kcal > 500, kcal < 10_000 else { return .failed(.unreadable) }
        // Food logs are about a tenth off even when they are complete.
        let error = max(100, 2 * (varied + pow(slopeError * kcalPerKg, 2)).squareRoot(), kcal * 0.05)
        let result = Expenditure(kcal: (kcal / 10).rounded() * 10, low: kcal - error, high: kcal + error, completeDays: complete.count,
                                 partialDays: partial.filter { $0.isComplete == nil }.map(\.day).sorted(), weeklyChangeKg: slope * 7)
        let confidence: Confidence = complete.count >= 21 && error < kcal * 0.08 ? .high : complete.count >= 14 && error < kcal * 0.15 ? .medium : .low
        return .estimated(result, Estimate(confidence: confidence, method: "Food logged on complete days, corrected by the change in your weight",
                                           low: result.low, high: result.high))
    }
}

enum DayDemand: String, Codable, CaseIterable, Sendable { case rest, normal, hardStrength, hardClimbing, longEndurance, brick }

struct MacroTargets: Codable, Equatable, Sendable {
    var kcal: Int
    var proteinG: Int
    var carbsG: Int
    var fatG: Int

    /// Moves carbohydrate with the training day. Protein stays, and fat never drops below a fifth of the energy.
    /// `trainingKcal` is what the sessions used, when it was measured.
    static func forDay(_ base: MacroTargets, demand: DayDemand, trainingKcal: Double? = nil, floor: Int? = nil) -> MacroTargets {
        let share: Double = switch demand {
        case .rest: -0.08
        case .normal: 0
        case .hardStrength, .hardClimbing: 0.06
        case .longEndurance: 0.15
        case .brick: 0.2
        }
        var change = Double(base.kcal) * share
        // Long sessions use more than a percentage can say. Half of the measured energy is added on the day itself.
        if demand == .longEndurance || demand == .brick, let trainingKcal { change = max(change, min(trainingKcal * 0.5, 1_200)) }
        var kcal = Int((Double(base.kcal) + change).rounded())
        if let floor { kcal = max(kcal, min(floor, base.kcal)) }
        let fat = max(base.fatG, Int((Double(kcal) * 0.2 / 9).rounded(.up)))
        let carbs = max(0, Int((Double(kcal - base.proteinG * 4 - fat * 9) / 4).rounded()))
        return MacroTargets(kcal: kcal, proteinG: base.proteinG, carbsG: carbs, fatG: fat)
    }
}
