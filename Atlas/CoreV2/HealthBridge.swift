import Foundation
import HealthKit

/// Rules for Apple Health data that need no access to the Health store.
enum HealthBridge {

    // MARK: - Sleep

    /// Noon to noon, so a night is never cut at midnight. The length follows clock changes.
    static func night(startingOn day: Date, calendar: Calendar = .current) -> DateInterval? {
        guard let start = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day),
              let next = calendar.date(byAdding: .day, value: 1, to: day),
              let end = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: next),
              start < end else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// Time asleep inside the window. Overlapping records from two devices count once.
    static func asleep(_ records: [DateInterval], during window: DateInterval) -> TimeInterval {
        var total: TimeInterval = 0
        var counted = window.start
        for record in records.sorted(by: { $0.start < $1.start }) {
            let start = max(record.start, counted)
            let end = min(record.end, window.end)
            guard start < end else { continue }
            total += end.timeIntervalSince(start)
            counted = end
        }
        return total
    }

    /// Hours for each night that has a record, oldest first and dated by the day it began.
    static func nightlyHours(
        _ records: [DateInterval], calendar: Calendar = .current
    ) -> [(date: Date, value: Double)] {
        var nights: [Date: (window: DateInterval, records: [DateInterval])] = [:]
        for record in records where record.duration > 0 {
            var day = calendar.startOfDay(for: record.start)
            if let window = night(startingOn: day, calendar: calendar), record.start < window.start {
                day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
            }
            while let window = night(startingOn: day, calendar: calendar), window.start < record.end {
                nights[day, default: (window, [])].records.append(record)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return nights.map { ($0.key, asleep($0.value.records, during: $0.value.window) / 3600) }
            .filter { $0.1 > 0 }
            .sorted { $0.0 < $1.0 }
    }

    // MARK: - Heart rate variability

    /// The median from 18:00 on the evening before until 11:00, for each day of the period that has a sample.
    static func mornings(
        _ samples: [(date: Date, value: Double)], in days: DateInterval, calendar: Calendar = .current
    ) -> [(date: Date, value: Double)] {
        var found: [Date: [Double]] = [:]
        for sample in samples where sample.value > 0 {
            let hour = calendar.component(.hour, from: sample.date)
            guard hour < 11 || hour >= 18, let day = calendar.date(
                byAdding: .day, value: hour >= 18 ? 1 : 0, to: calendar.startOfDay(for: sample.date)
            ), days.covers(day) else { continue }
            found[day, default: []].append(sample.value)
        }
        return found.map { day, values in
            let values = values.sorted(), middle = values.count / 2
            return (day, values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle])
        }.sorted { $0.0 < $1.0 }
    }

    // MARK: - Runs

    struct Stretch: Sendable {
        let start: Date
        let end: Date
        let meters: Double
    }

    /// One split per full kilometer. The time at each boundary is interpolated inside its record.
    static func splits(_ stretches: [Stretch], from start: Date) -> [KmSplit] {
        // A longer record can't show when each kilometer inside it ended.
        guard stretches.allSatisfy({ $0.meters <= 1000 }) else { return [] }
        var splits: [KmSplit] = []
        var splitStart = start
        var covered = 0.0
        for stretch in stretches.sorted(by: { $0.start < $1.start }) where stretch.meters > 0 {
            let missing = 1000 - covered
            guard stretch.meters >= missing else {
                covered += stretch.meters
                continue
            }
            let boundary = stretch.start.addingTimeInterval(
                stretch.end.timeIntervalSince(stretch.start) * missing / stretch.meters
            )
            splits.append(KmSplit(km: splits.count + 1,
                                  paceSecPerKm: Int(boundary.timeIntervalSince(splitStart).rounded()),
                                  heartRate: nil))
            splitStart = boundary
            covered = stretch.meters - missing
        }
        return splits
    }

    /// Prefers the climb the watch recorded. Flights are a rough stand-in at 3 meters each.
    static func elevationGain(recorded: HKQuantity?, flights: Double?) -> Double? {
        if let recorded, recorded.is(compatibleWith: .meter()) { return recorded.doubleValue(for: .meter()) }
        guard let flights, flights > 0 else { return nil }
        return flights * 3
    }

    // MARK: - Workout types

    static func category(of type: HKWorkoutActivityType) -> (type: String, subtype: String?) {
        switch type {
        case .running: ("run", "long_run")
        case .swimming: ("swim", nil)
        case .traditionalStrengthTraining, .functionalStrengthTraining, .highIntensityIntervalTraining: ("lift", nil)
        default: ("other", nil)
        }
    }

    // MARK: - Nutrition

    struct Meal: Sendable {
        let id: UUID
        let loggedAt: Date
        var calories: Double?
        var protein: Double?
        var carbohydrates: Double?
        var fat: Double?
        var fiber: Double?
        var sugar: Double?
        var sodiumMilligrams: Double?
    }

    static let mealKey = "atlasFoodLogId"
    static let nutritionTypes: [HKQuantityTypeIdentifier] = [
        .dietaryEnergyConsumed, .dietaryProtein, .dietaryCarbohydrates,
        .dietaryFatTotal, .dietaryFiber, .dietarySugar, .dietarySodium
    ]

    /// Saving the same meal again replaces its samples, because Health keeps the
    /// newest version for each identifier.
    static func samples(for meal: Meal, savedAt: Date = .now) -> [HKQuantitySample] {
        let values: [(HKQuantityTypeIdentifier, Double?, HKUnit)] = [
            (.dietaryEnergyConsumed, meal.calories, .kilocalorie()),
            (.dietaryProtein, meal.protein, .gram()),
            (.dietaryCarbohydrates, meal.carbohydrates, .gram()),
            (.dietaryFatTotal, meal.fat, .gram()),
            (.dietaryFiber, meal.fiber, .gram()),
            (.dietarySugar, meal.sugar, .gram()),
            (.dietarySodium, meal.sodiumMilligrams, .gramUnit(with: .milli))
        ]
        let id = meal.id.uuidString.lowercased()
        return values.compactMap { identifier, value, unit in
            guard let value, value.isFinite, value > 0 else { return nil }
            return HKQuantitySample(
                type: HKQuantityType(identifier), quantity: HKQuantity(unit: unit, doubleValue: value),
                start: meal.loggedAt, end: meal.loggedAt,
                metadata: [mealKey: id,
                           HKMetadataKeySyncIdentifier: "atlas.meal.\(id).\(identifier.rawValue)",
                           HKMetadataKeySyncVersion: Int(savedAt.timeIntervalSince1970 * 1000)]
            )
        }
    }
}
