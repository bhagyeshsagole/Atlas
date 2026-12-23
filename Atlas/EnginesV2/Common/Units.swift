import Foundation

/// Exact conversions. Everything that is only roughly true returns an `Estimate` with it.
enum Units {
    static let kgPerPound = 0.45359237
    static let kmPerMile = 1.609344
    static let metersPerYard = 0.9144
    static let metersPerFoot = 0.3048
    static let mlPerFluidOunce = 29.5735295625

    static func kg(pounds: Double) -> Double { pounds * kgPerPound }
    static func pounds(kg: Double) -> Double { kg / kgPerPound }
    static func km(miles: Double) -> Double { miles * kmPerMile }
    static func miles(km: Double) -> Double { km / kmPerMile }
    static func meters(yards: Double) -> Double { yards * metersPerYard }
    static func yards(meters: Double) -> Double { meters / metersPerYard }
    static func feet(meters: Double) -> Double { meters / metersPerFoot }
    static func celsius(fahrenheit: Double) -> Double { (fahrenheit - 32) / 1.8 }
    static func fahrenheit(celsius: Double) -> Double { celsius * 1.8 + 32 }
    static func milliliters(fluidOunces: Double) -> Double { fluidOunces * mlPerFluidOunce }
    static func fluidOunces(milliliters: Double) -> Double { milliliters / mlPerFluidOunce }

    /// Seconds for one kilometer from seconds for one mile, and back.
    static func pacePerKm(perMile seconds: Double) -> Double { seconds / kmPerMile }
    static func pacePerMile(perKm seconds: Double) -> Double { seconds * kmPerMile }
    /// Nil for a pace of zero, which has no speed.
    static func kph(pacePerKm seconds: Double) -> Double? { seconds > 0 ? 3_600 / seconds : nil }
    static func mph(pacePerMile seconds: Double) -> Double? { seconds > 0 ? 3_600 / seconds : nil }
    static func pacePerKm(kph: Double) -> Double? { kph > 0 ? 3_600 / kph : nil }

    /// Minutes and seconds, or hours with them.
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "" }
        let whole = Int(seconds.rounded())
        let rest = String(format: "%02d", whole % 60)
        return whole >= 3_600 ? "\(whole / 3_600):" + String(format: "%02d", whole / 60 % 60) + ":" + rest : "\(whole / 60):" + rest
    }
}
