import Foundation

/// Body measurements the athlete types, in the unit they chose. Nil means the text can't be saved as it is.
/// An empty field is for the form to handle, because it clears the value.
enum ProfileInput {
    static func heightCm(_ text: String, locale: Locale = .current) -> Double? {
        TypedNumber.value(text, locale: locale).flatMap { (50...300) ~= $0 ? $0 : nil }
    }

    /// `current` is the saved weight. Text that still shows it returns it unchanged, so saving a name doesn't move the
    /// weight by the rounding between pounds and kilograms.
    static func weightKg(_ text: String, unit: String, current: Double? = nil, locale: Locale = .current) -> Double? {
        if let current, text.trimmed == weight(current, unit: unit, locale: locale) { return current }
        return TypedNumber.value(text, locale: locale).map { unit == "kg" ? $0 : WeightConversion.kg(fromLb: $0) }
            .flatMap { (20...500) ~= $0 ? $0 : nil }
    }

    /// The saved weight for the field, with one decimal when it needs one.
    static func weight(_ kg: Double, unit: String, locale: Locale = .current) -> String {
        (unit == "kg" ? kg : WeightConversion.lb(fromKg: kg))
            .formatted(.number.precision(.fractionLength(0...1)).grouping(.never).locale(locale))
    }
}

/// The daily nutrition goals on the form.
struct NutritionGoalInput: Equatable {
    enum Field: CaseIterable { case calories, protein, fiber }

    var calories = ""
    var protein = ""
    /// Empty means no fiber goal.
    var fiber = ""

    /// Nil when a field can't be saved. `invalid` says which.
    func goals(locale: Locale = .current) -> (calories: Int, protein: Int, fiber: Int?)? {
        guard invalid(locale: locale).isEmpty, let calories = Self.whole(calories, locale), let protein = Self.whole(protein, locale) else { return nil }
        return (calories, protein, Self.whole(fiber, locale))
    }

    func invalid(locale: Locale = .current) -> Set<Field> {
        Set(Field.allCases.filter { field in
            switch field {
            case .calories: Self.whole(calories, locale) == nil
            case .protein: Self.whole(protein, locale) == nil
            case .fiber: !fiber.trimmed.isEmpty && Self.whole(fiber, locale) == nil
            }
        })
    }

    /// A positive whole number, also with the thousands separator of the region.
    private static func whole(_ text: String, _ locale: Locale) -> Int? {
        let parts = text.trimmed.components(separatedBy: locale.groupingSeparator ?? ",")
        guard parts.count == 1 || parts.dropFirst().allSatisfy({ $0.count == 3 }), let value = Int(parts.joined()) else { return nil }
        return (1...99_999) ~= value ? value : nil
    }
}
