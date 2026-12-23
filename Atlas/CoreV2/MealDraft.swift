import Foundation

/// A meal on the entry form. It keeps its IDs until it is saved, so keep one draft for as long as the form is open.
struct MealDraft {
    struct Macros: Equatable {
        var calories: Int?
        var proteinG: Double?
        var carbsG: Double?
        var fatG: Double?
        var fiberG: Double?
        var isEmpty: Bool { self == Macros() }
    }

    struct Food: Identifiable {
        let id = UUID()
        /// The amount always scales from here. Zero grams can't be scaled back, and repeated rounding would drift.
        fileprivate let estimate: NutritionEstimateItem
        fileprivate(set) var item: NutritionEstimateItem
    }

    var mealType: String
    /// What the athlete wrote.
    var text = ""
    /// Typed by the athlete, or the total of an estimate that names no foods. Unused while there are foods.
    var macros = Macros()
    /// What the estimate advises to do next.
    private(set) var note = ""
    private(set) var foods: [Food] = []
    /// The day the meal belongs to, when it isn't today.
    var day: Date?
    private let id = UUID()

    init(mealType: String = "breakfast", day: Date? = nil) {
        self.mealType = mealType
        self.day = day
    }

    var canSave: Bool { !text.trimmed.isEmpty || macros.calories != nil || !foods.isEmpty }

    /// True when only a description would be saved. Ask for an estimate first. If that fails, tell the athlete that the
    /// meal has no numbers before saving it.
    var needsEstimate: Bool { foods.isEmpty && macros.calories == nil && macros.proteinG == nil && !text.trimmed.isEmpty }

    /// What the meal adds up to with the current amounts.
    var total: Macros {
        guard !foods.isEmpty else { return macros }
        func sum(_ value: KeyPath<NutritionEstimateItem, Double>) -> Double { foods.map { $0.item[keyPath: value] }.reduce(0, +) }
        return Macros(calories: foods.map(\.item.calories).reduce(0, +), proteinG: sum(\.protein_g), carbsG: sum(\.carbs_g),
                      fatG: sum(\.fat_g), fiberG: sum(\.fiber_g))
    }

    /// Which foods to look at before saving, and the range of the total. Nil when the athlete typed the numbers.
    var review: FoodReview? {
        guard !foods.isEmpty else { return nil }
        return FoodReview(foods.map { food in
            FoodReview.Food(id: food.id, name: food.item.name, grams: food.item.isRescalable ? food.item.grams : nil, kcal: Double(food.item.calories),
                            proteinG: food.item.protein_g, carbsG: food.item.carbs_g, fatG: food.item.fat_g, stated: food.item.confidence)
        })
    }

    mutating func apply(_ estimate: NutritionEstimate) {
        foods = estimate.items.map { Food(estimate: $0, item: $0) }
        note = estimate.brief_note
        macros = foods.isEmpty ? Macros(calories: estimate.calories, proteinG: estimate.protein_g, carbsG: estimate.carbs_g,
                                        fatG: estimate.fat_g, fiberG: estimate.fiber_g) : Macros()
    }

    /// Scales the food on the device, without another estimate.
    mutating func setGrams(_ grams: Double, of food: Food.ID) {
        guard let index = foods.firstIndex(where: { $0.id == food }), grams.isFinite, grams >= 0 else { return }
        foods[index].item = foods[index].estimate.scaled(toGrams: grams)
    }

    mutating func remove(_ food: Food.ID) { foods.removeAll { $0.id == food } }

    mutating func removeEstimate() {
        foods = []
        note = ""
        macros = Macros()
    }

    /// A meal for an earlier day gets the current time on that day.
    func date(now: Date = .now, calendar: Calendar = .current) -> Date {
        guard let day, !calendar.isDate(day, inSameDayAs: now) else { return now }
        let time = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(bySettingHour: time.hour ?? 12, minute: time.minute ?? 0, second: time.second ?? 0, of: day) ?? day
    }

    var entries: [(id: UUID, name: String, item: NutritionEstimateItem?)] {
        guard foods.isEmpty else { return foods.map { ($0.id, $0.item.name, $0.item) } }
        return canSave ? [(id, text.trimmed.isEmpty ? mealType.capitalized : text.trimmed, nil)] : []
    }
}
