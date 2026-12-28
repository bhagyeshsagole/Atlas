import Foundation

/// Blank fields explicitly clear a saved value. An invalid field never reaches the service.
struct MealNumbers {
    let macros: MealDraft.Macros
    let unusual: Bool

    init?(calories: String, protein: String, carbs: String, fat: String, fiber: String, locale: Locale = .current) {
        let grams = [protein, carbs, fat, fiber]
        let kcal = Int(calories.trimmed)
        guard calories.trimmed.isEmpty || kcal != nil,
              grams.allSatisfy({ Self.validAmount($0, locale: locale) }) else { return nil }
        let values = grams.map { TypedNumber.value($0, locale: locale) }
        let check = MacroEntry(calories: kcal ?? 0, proteinG: values[0] ?? 0, carbsG: values[1],
                               fatG: values[2], fiberG: values[3])
        guard check.isPossible else { return nil }
        macros = .init(calories: kcal, proteinG: values[0], carbsG: values[1], fatG: values[2], fiberG: values[3])
        unusual = check.isUnusual
    }

    static func validAmount(_ text: String, locale: Locale = .current) -> Bool {
        text.trimmed.isEmpty || (TypedNumber.value(text, locale: locale) ?? -1) >= 0
    }

    static func text(_ amount: Double, locale: Locale = .current) -> String {
        let digits = String(amount)
        let short = digits.hasSuffix(".0") ? String(digits.dropLast(2)) : digits
        return short.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }
}
