import SwiftUI

// MARK: - UserPreferences
// Shared singleton loaded once on login from the user's profile.
// Inject via .environment(preferences) at the app root so every view can read it.

@Observable
@MainActor
final class UserPreferences {

    static let shared = UserPreferences()

    private static let trackedEntriesKey = "atlas.trackedWorkoutEntries.v1"
    private static let weightUnitKey = "atlas.preferences.weightUnit"
    private static let distanceUnitKey = "atlas.preferences.distanceUnit"

    private init() {
        trackedWorkoutEntries = Self.loadEntries()
        weightUnit = UserDefaults.standard.string(forKey: Self.weightUnitKey) ?? "lb"
        distanceUnit = UserDefaults.standard.string(forKey: Self.distanceUnitKey) ?? "km"
    }

    var weightUnit: String {           // "lb" | "kg"
        didSet { UserDefaults.standard.set(weightUnit, forKey: Self.weightUnitKey) }
    }
    var distanceUnit: String {         // "km" | "mi"
        didSet { UserDefaults.standard.set(distanceUnit, forKey: Self.distanceUnitKey) }
    }

    var trackedWorkoutEntries: [TrackedWorkoutEntry] {
        didSet { Self.saveEntries(trackedWorkoutEntries) }
    }

    // MARK: - Tracked workout persistence

    private static func loadEntries() -> [TrackedWorkoutEntry] {
        guard
            let data = UserDefaults.standard.data(forKey: trackedEntriesKey),
            let entries = try? JSONDecoder().decode([TrackedWorkoutEntry].self, from: data),
            !entries.isEmpty
        else {
            return [
                TrackedWorkoutEntry(type: .strength, weeklyTarget: 4),
                TrackedWorkoutEntry(type: .running, weeklyTarget: 2),
            ]
        }
        return entries
    }

    private static func saveEntries(_ entries: [TrackedWorkoutEntry]) {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: trackedEntriesKey)
        }
    }

    // MARK: - Load from profile

    func load(from profile: UserProfile) {
        weightUnit   = profile.preferred_unit
        distanceUnit = profile.preferred_distance_unit ?? "km"
    }

    // MARK: - Display helpers

    func displayWeight(_ lbs: Double) -> String {
        if weightUnit == "kg" {
            let kg = WeightConversion.kg(fromLb: lbs)
            return kg.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(kg)) kg"
                : String(format: "%.1f kg", kg)
        }
        return lbs.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(lbs)) lb"
            : String(format: "%.1f lb", lbs)
    }

    func displayWeightShort(_ lbs: Double) -> String {
        if weightUnit == "kg" {
            let kg = WeightConversion.kg(fromLb: lbs)
            return kg.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(kg))"
                : String(format: "%.1f", kg)
        }
        return lbs.truncatingRemainder(dividingBy: 1) == 0
            ? "\(Int(lbs))"
            : String(format: "%.1f", lbs)
    }

    var weightUnitLabel: String { weightUnit }

    func displayDistance(_ km: Double) -> String {
        if distanceUnit == "mi" {
            return String(format: "%.2f mi", km / 1.609344)
        }
        return String(format: "%.2f km", km)
    }

    /// A pace is stored in whole seconds for a kilometer. Rounding keeps a goal of 8:00 a mile from showing as 7:59.
    func displayPace(_ secPerKm: Int) -> String {
        let unit = distanceUnit == "mi" ? "mi" : "km"
        return RunGoalInput.pace(secPerKm, unit: unit) + " /" + unit
    }
}
