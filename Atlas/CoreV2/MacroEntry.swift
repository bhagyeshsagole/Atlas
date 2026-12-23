import Foundation

/// The numbers for one meal, from a form or from Siri.
struct MacroEntry: Equatable {
    var calories: Int
    var proteinG: Double
    var carbsG: Double?
    var fatG: Double?
    var fiberG: Double?

    private var grams: [Double] { [proteinG] + [carbsG, fatG, fiberG].compactMap { $0 } }

    /// A meal can't have a negative or endless amount.
    var isPossible: Bool { calories >= 0 && grams.allSatisfy { $0.isFinite && $0 >= 0 } }

    /// More than most people eat in a day. Usually an extra digit, so ask before saving.
    var isUnusual: Bool {
        calories > 4_000 || proteinG > 300 || (carbsG ?? 0) > 600 || (fatG ?? 0) > 300 || (fiberG ?? 0) > 100
    }
}

/// Reads a number the athlete typed. The decimal keypad shows the separator of their region,
/// so "62,5" and "62.5" are both sixty-two and a half.
enum TypedNumber {
    static func value(_ text: String, locale: Locale = .current) -> Double? {
        let text = text.trimmingCharacters(in: .whitespaces)
        let plain = locale.decimalSeparator == "," ? text.replacingOccurrences(of: ",", with: ".") : text
        guard let value = Double(plain), value.isFinite else { return nil }
        return value
    }
}
