import Foundation

/// Looks at each food an estimate returned and says which ones the athlete should check. It never saves anything.
struct FoodReview: Equatable, Sendable {
    struct Food: Equatable, Identifiable, Sendable {
        let id: UUID
        var name: String
        var grams: Double?
        var kcal: Double
        var proteinG: Double
        var carbsG: Double
        var fatG: Double
        /// What the assistant said about its own guess, if it said something.
        var stated: Confidence?
    }

    enum Doubt: String, Equatable, Sendable {
        /// Calories and macros of the same food disagree.
        case numbersDisagree
        case noPortion
        case unusualPortion
        case assistantUnsure
    }

    struct Check: Equatable, Identifiable, Sendable {
        let id: UUID
        let confidence: Confidence
        let doubts: [Doubt]
        var needsLook: Bool { confidence == .low }
    }

    let checks: [Check]
    /// The total with a range that widens for each uncertain food. The range is a rule of thumb and not a measurement.
    let kcal: Double
    let low: Double
    let high: Double
    /// Foods to look at before saving, the largest first.
    let first: [UUID]

    init(_ foods: [Food]) {
        var checks: [Check] = [], spread = 0.0
        for food in foods {
            var doubts: [Doubt] = []
            let fromMacros = food.proteinG * 4 + food.carbsG * 4 + food.fatG * 9
            // Fiber, alcohol and rounding explain small gaps.
            if abs(food.kcal - fromMacros) > max(40, food.kcal * 0.25) { doubts.append(.numbersDisagree) }
            if let grams = food.grams, grams > 0 {
                // Nothing edible has more than 9 kcal per gram.
                if food.kcal / grams > 9.2 || grams > 1_500 { doubts.append(.unusualPortion) }
            } else {
                doubts.append(.noPortion)
            }
            if food.stated == .low { doubts.append(.assistantUnsure) }
            let isLow = doubts.contains { $0 != .noPortion }
            // High needs the assistant's own word for it, because a photo never shows oil or sugar.
            let confidence: Confidence = isLow ? .low : doubts.isEmpty && food.stated == .high ? .high : .medium
            checks.append(Check(id: food.id, confidence: confidence, doubts: doubts))
            spread += food.kcal * (confidence == .low ? 0.4 : confidence == .medium ? 0.25 : 0.15)
        }
        self.checks = checks
        kcal = foods.map(\.kcal).reduce(0, +)
        low = max(0, kcal - spread)
        high = kcal + spread
        let unsure = Set(checks.filter(\.needsLook).map(\.id))
        first = foods.filter { unsure.contains($0.id) }.sorted { $0.kcal > $1.kcal }.map(\.id)
    }
}

/// How mornings after a day of eating well below the target compare with other mornings.
struct FuelPattern: Equatable, Sendable {
    static let minimum = 5
    /// A day counts as short below this share of its target.
    static let short = 0.8

    let vital: Vital
    /// The average after short days, minus the average after the others.
    let difference: Double
    let shortDays: Int
    let otherDays: Int
    let isClear: Bool

    /// Only days the athlete marked as complete count. A day with a forgotten dinner would look short.
    static func find(_ intake: [IntakeDay], target: Double, against vital: DailyVital, calendar: Calendar = .current) -> ViewState<FuelPattern> {
        guard target > 0 else { return .empty }
        let complete = Dictionary(intake.filter { $0.isComplete == true }.map { (calendar.startOfDay(for: $0.day), $0.kcal) }, uniquingKeysWith: +)
        var low: [Double] = [], rest: [Double] = []
        for morning in vital.days where !morning.isSubstitute {
            guard let before = calendar.date(byAdding: .day, value: -1, to: morning.day), let kcal = complete[before] else { continue }
            if kcal < target * short { low.append(morning.value) } else { rest.append(morning.value) }
        }
        guard !low.isEmpty || !rest.isEmpty else { return .empty }
        guard low.count >= minimum, rest.count >= minimum else {
            return .insufficientData(daysCollected: min(low.count, rest.count), required: minimum)
        }
        let (difference, isClear) = Groups.compare(low, rest)
        return .ready(FuelPattern(vital: vital.vital, difference: difference, shortDays: low.count, otherDays: rest.count, isClear: isClear))
    }
}

/// The difference between two groups of days, and whether it is larger than their usual variation.
enum Groups {
    static func compare(_ one: [Double], _ other: [Double]) -> (difference: Double, isClear: Bool) {
        func mean(_ values: [Double]) -> Double { values.reduce(0, +) / Double(values.count) }
        func error(_ values: [Double]) -> Double {
            let middle = mean(values)
            return values.map { ($0 - middle) * ($0 - middle) }.reduce(0, +) / Double(values.count - 1) / Double(values.count)
        }
        let difference = mean(one) - mean(other)
        return (difference, abs(difference) > 2 * (error(one) + error(other)).squareRoot() && difference != 0)
    }
}
