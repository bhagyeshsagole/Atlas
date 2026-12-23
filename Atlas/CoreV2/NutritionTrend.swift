import Foundation

/// The meals of a period by local day.
struct NutritionTrend {
    let period: TrainingPeriod
    let meals: [Date: [FoodLog]]

    /// One request for the whole period. It throws when the answer is unknown, so a failed day can't pass for a day without food.
    @MainActor
    static func load(_ period: TrainingPeriod, for account: UUID, from service: NutritionService = .shared, now: Date = .now) async throws -> NutritionTrend {
        let days = period.interval(now: now)
        let last = min(now, days.end.addingTimeInterval(-1))
        guard days.start <= last else { return NutritionTrend(period: period, meals: [:]) }
        return try await NutritionTrend(period: period, meals: service.logsByDay(from: days.start, to: last, userId: account))
    }

    /// Days with calories, oldest first.
    var logged: [(day: Date, summary: DailyNutritionSummary)] {
        meals.map { (day: $0.key, summary: DailyNutritionSummary($0.value)) }
            .filter { $0.summary.totalCalories > 0 }
            .sorted { $0.day < $1.day }
    }

    /// The average of the days with calories. Nil when there are none, which is different from zero.
    func average(_ value: KeyPath<DailyNutritionSummary, Double>) -> Double? {
        let values = logged.map { $0.summary[keyPath: value] }
        return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    struct Bar: Identifiable {
        let interval: DateInterval
        let total: Double
        let daysLogged: Int
        var id: Date { interval.start }
        /// Compare this with a daily goal. A week or a month in one bar can't be.
        var perDay: Double? { daysLogged == 0 ? nil : total / Double(daysLogged) }
    }

    func bars(_ value: KeyPath<DailyNutritionSummary, Double>, now: Date = .now) -> [Bar] {
        let logged = logged
        return period.bars(now: now).map { interval in
            let days = logged.filter { interval.covers($0.day) }
            return Bar(interval: interval, total: days.map { $0.summary[keyPath: value] }.reduce(0, +), daysLogged: days.count)
        }
    }

    /// The same rule as the seven-day card.
    func status(of day: Date, goals: NutritionGoals?, now: Date = .now) -> NutritionDayStatus {
        NutritionDayStatus(meals: meals[period.calendar.startOfDay(for: day)] ?? [], goals: goals,
                           isToday: period.calendar.isDate(day, inSameDayAs: now))
    }
}

extension DailyNutritionSummary {
    init(_ logs: [FoodLog]) {
        func sum(_ value: KeyPath<FoodLog, Double?>) -> Double { logs.compactMap { $0[keyPath: value] }.reduce(0, +) }
        self.init(totalCalories: logs.compactMap(\.calories).reduce(0, +), totalProteinG: sum(\.protein_g), totalCarbsG: sum(\.carbs_g),
                  totalFatG: sum(\.fat_g), totalFiberG: sum(\.fiber_g), totalSugarG: sum(\.sugar_g), totalSodiumMg: sum(\.sodium_mg),
                  totalSaturatedFatG: sum(\.saturated_fat_g), logs: logs)
    }

    /// For the key paths of a trend.
    var calories: Double { Double(totalCalories) }

    /// The meals that brought the most of one nutrient, and how many smaller ones are left.
    func sources(of nutrient: KeyPath<FoodLog, Double?>, top: Int = 4) -> (meals: [(meal: FoodLog, amount: Double)], others: Int) {
        let found = logs.compactMap { log in log[keyPath: nutrient].flatMap { $0 > 0 ? (meal: log, amount: $0) : nil } }
            .sorted { $0.amount > $1.amount }
        return (Array(found.prefix(top)), max(0, found.count - top))
    }
}
