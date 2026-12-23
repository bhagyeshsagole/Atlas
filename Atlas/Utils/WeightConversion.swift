import Foundation

// MARK: - WeightConversion
// Single source of truth for lb <-> kg conversion.
//
// Previously call sites independently hardcoded `* 0.453592` and `/ 2.20462`.
// Those two literals are only reciprocal to ~5 decimal places, so a value
// that round-trips through a rounded display value (e.g. a kg hint shown to
// 1 decimal place in ActiveWorkoutView) can land up to ~0.1-0.2 lb away from
// the original — enough to flip an exact-threshold PR/goal comparison.
enum WeightConversion {
    /// Exact defined conversion factor (international avoirdupois pound).
    static let kgPerLb: Double = 0.45359237
    static let lbPerKg: Double = 1.0 / kgPerLb

    static func kg(fromLb lb: Double) -> Double { lb * kgPerLb }
    static func lb(fromKg kg: Double) -> Double { kg * lbPerKg }

    /// Tolerance for weight-threshold comparisons (PR hits, goal completion)
    /// that may be comparing a value which passed through a rounded display
    /// unit round-trip. Covers the ~0.1-0.2 lb rounding artifact described above.
    static let prToleranceLb: Double = 0.15
}
