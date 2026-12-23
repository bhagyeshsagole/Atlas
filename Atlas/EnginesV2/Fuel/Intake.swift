import Foundation

/// Something logged in one tap.
struct IntakeEntry: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case water, caffeine, electrolytes, supplement }
    var id = UUID()
    var kind: Kind
    /// Milliliters for water, milligrams for caffeine and electrolytes, a count for supplements.
    var amount: Double
    var name: String?
    var date: Date
}

/// Caffeine left in the body, from the usual half-life. People differ a lot, so the result is always a range.
struct CaffeineEstimate: Equatable, Sendable {
    static let halfLife = 5.0
    /// Healthy adults, as the Institute of Medicine reports them.
    static let slowest = 9.5, fastest = 1.5

    let mg: Double
    let low: Double
    let high: Double

    static func left(_ entries: [IntakeEntry], at date: Date) -> CaffeineEstimate {
        func amount(_ halfLife: Double) -> Double {
            entries.filter { $0.kind == .caffeine && $0.date <= date && $0.amount > 0 }
                .map { $0.amount * pow(0.5, date.timeIntervalSince($0.date) / 3_600 / halfLife) }.reduce(0, +)
        }
        return CaffeineEstimate(mg: amount(halfLife), low: amount(fastest), high: amount(slowest))
    }

    /// Hours before bed to stop. A 2024 trial found no effect of 100 mg at 4 hours and an effect of 400 mg at 12 hours.
    /// Doses between them are read off a straight line, which is Atlas's own estimate.
    static func hoursBeforeBed(mg: Double) -> Double { min(max(4 + (mg - 100) / 300 * 8, 4), 12) }

    static func cutoff(mg: Double, bedtime: Date) -> Date { bedtime.addingTimeInterval(-hoursBeforeBed(mg: mg) * 3_600) }
}

/// Food the athlete logged before, ready to log again.
struct MealMemory: Sendable {
    struct Item: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let mealType: String
        let date: Date
        let kcal: Int?
        let proteinG: Double?
        let carbsG: Double?
        let fatG: Double?
        var fiberG: Double?
    }

    struct Frequent: Equatable, Identifiable, Sendable {
        /// The newest entry, whose numbers are used.
        let item: Item
        let count: Int
        var id: UUID { item.id }
    }

    let items: [Item]

    /// Two or more times in 60 days, most often first. Entries without numbers can't be logged again.
    func frequent(for mealType: String? = nil, now: Date, limit: Int = 12) -> [Frequent] {
        let recent = items.filter { $0.kcal != nil && now.timeIntervalSince($0.date) < 60 * 86_400 && (mealType == nil || $0.mealType == mealType) }
        return Dictionary(grouping: recent) { $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) }
            .compactMap { _, found in found.count > 1 ? Frequent(item: found.max { $0.date < $1.date }!, count: found.count) : nil }
            .sorted { ($1.count, $0.item.name) < ($0.count, $1.item.name) }.prefix(limit).map { $0 }
    }

    /// Copies of a day's meals for another day, at the same local times. Each copy keeps the ID it gets here, so saving twice is safe.
    func copies(of day: Date, to target: Date, calendar: Calendar = .current) -> [Item] {
        items.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }.map { item in
            let time = calendar.dateComponents([.hour, .minute], from: item.date)
            let date = calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: 0, of: target) ?? target
            return Item(id: UUID(), name: item.name, mealType: item.mealType, date: date, kcal: item.kcal, proteinG: item.proteinG,
                        carbsG: item.carbsG, fatG: item.fatG, fiberG: item.fiberG)
        }
    }

    /// Known meals that fit what is left today, with the most protein first. Nothing is made up.
    func ideas(remaining: MacroTargets, now: Date, limit: Int = 5) -> [Frequent] {
        frequent(now: now, limit: 100).filter { meal in
            guard let kcal = meal.item.kcal, kcal > 0 else { return false }
            return kcal <= remaining.kcal + 50 && (meal.item.fatG ?? 0) <= Double(remaining.fatG) + 10
        }.sorted { ($0.item.proteinG ?? 0) > ($1.item.proteinG ?? 0) }.prefix(limit).map { $0 }
    }
}
