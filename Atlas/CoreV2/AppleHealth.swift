import Foundation
import HealthKit

/// Reads Apple Health for the new stores, with the device that made each value. The existing `HealthKitService` still
/// asks for access and writes meals.
struct AppleHealth: HealthSource {
    private let store = HKHealthStore()

    /// The question was asked when Health has nothing left to ask.
    var wasAsked: Bool {
        get async {
            guard HKHealthStore.isHealthDataAvailable() else { return true }
            return (try? await store.statusForAuthorizationRequest(toShare: [], read: [HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN), HKCategoryType(.sleepAnalysis)])) == .unnecessary
        }
    }

    func readings(in days: DateInterval) async -> [Reading] {
        async let heart = daily(.restingHeartRate, .count().unitDivided(by: .minute()), .restingHeartRate, days)
        async let breathing = breaths(days)
        async let variability = mornings(days)
        async let sleep = sleepReadings(days)
        return await heart + breathing + variability + sleep
    }

    func nights(in days: DateInterval) async -> [Night] {
        let calendar = Calendar.current, all = await asleep(days).flatMap(\.value)
        return HealthBridge.nightlyHours(all, calendar: calendar).compactMap { night in
            guard let window = HealthBridge.night(startingOn: night.date, calendar: calendar), let day = calendar.date(byAdding: .day, value: 1, to: night.date) else { return nil }
            let inside = all.filter { $0.start < window.end && $0.end > window.start }
            guard let start = inside.map(\.start).min(), let end = inside.map(\.end).max(), start < end else { return nil }
            return Night(day: day, asleep: DateInterval(start: start, end: end), hours: night.value)
        }
    }

    func weighings(in days: DateInterval) async -> [Weighing] {
        let calendar = Calendar.current
        // The first of a day, because weight rises with food and drink.
        return Dictionary(grouping: await quantities(.bodyMass, days)) { calendar.startOfDay(for: $0.startDate) }.compactMap { day, samples in
            samples.min { $0.startDate < $1.startDate }.map { Weighing(day: day, kg: $0.quantity.doubleValue(for: .gramUnit(with: .kilo))) }
        }.sorted { $0.day < $1.day }
    }

    func effort(during workout: DateInterval) async -> [EffortTrace.Sample] {
        async let heart = quantities(.heartRate, workout)
        async let distance = quantities(.distanceWalkingRunning, workout)
        let beats = Self.oneSource(await heart), stretches = Self.oneSource(await distance)
        return EffortTrace.build(from: workout.start, beats: beats.map { ($0.startDate, $0.quantity.doubleValue(for: .count().unitDivided(by: .minute()))) },
                                 stretches: stretches.map { (DateInterval(start: $0.startDate, end: $0.endDate), $0.quantity.doubleValue(for: .meter())) })
    }

    func steps(during workout: DateInterval) async -> Double? {
        // Health adds up its devices without counting a step twice.
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.stepCount), predicate: HKQuery.predicateForSamples(withStart: workout.start, end: workout.end)), options: .cumulativeSum)
        return try? await query.result(for: store)?.sumQuantity()?.doubleValue(for: .count())
    }

    func save(_ meal: Tables.MealWrite) async {
        // Without permission nothing is written, and the meal is still in Atlas.
        try? await HealthKitService.shared.writeNutrition(foodLogId: meal.id, loggedAt: meal.loggedAt, calories: meal.calories, proteinG: meal.proteinG, carbsG: meal.carbsG,
                                                          fatG: meal.fatG, fiberG: meal.fiberG, sugarG: meal.sugarG, sodiumMg: meal.sodiumMg)
    }

    func heartLimits() async -> (maximum: Int?, age: Int?) {
        let year = DateInterval(start: .now.addingTimeInterval(-365 * 86_400), end: .now)
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate), predicate: HKQuery.predicateForSamples(withStart: year.start, end: year.end)), options: .discreteMax)
        let highest = try? await query.result(for: store)?.maximumQuantity()?.doubleValue(for: .count().unitDivided(by: .minute()))
        let born = (try? store.dateOfBirthComponents()).flatMap { Calendar(identifier: .gregorian).date(from: $0) }
        let age = born.flatMap { Calendar.current.dateComponents([.year], from: $0, to: .now).year }.flatMap { (0...120).contains($0) ? $0 : nil }
        return (highest.flatMap { (120...230).contains($0) ? Int($0) : nil }, age)
    }

    func person() async -> PersonFacts {
        guard HKHealthStore.isHealthDataAvailable() else { return PersonFacts() }
        // Health throws for what it wasn't allowed to share, and answers "not set" for what nobody entered.
        let sex: Sex? = switch (try? store.biologicalSex())?.biologicalSex {
        case .female: .female
        case .male: .male
        case .other: .other
        default: nil
        }
        let heights = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.height))], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        let height = (try? await heights.result(for: store))?.first?.quantity.doubleValue(for: .meterUnit(with: .centi))
        return PersonFacts(sex: sex, birthYear: (try? store.dateOfBirthComponents())?.year.flatMap { $0 >= 1_900 ? $0 : nil }, heightCm: height.flatMap { (50...300).contains($0) ? ($0 * 10).rounded() / 10 : nil })
    }

    func sleepingPulse(during nights: [Night]) async -> [Reading] {
        guard !nights.isEmpty else { return [] }
        // Only the nights, because a watch writes the pulse all day.
        let windows = nights.map { HKQuery.predicateForSamples(withStart: $0.asleep.start, end: $0.asleep.end) }
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(.heartRate), predicate: NSCompoundPredicate(orPredicateWithSubpredicates: windows))], sortDescriptors: [SortDescriptor(\.startDate)])
        let samples = (try? await query.result(for: store)) ?? [], unit = HKUnit.count().unitDivided(by: .minute())
        return SleepingPulse.readings(samples.map { .init(source: Self.source($0), date: $0.startDate, rate: $0.quantity.doubleValue(for: unit)) }, nights: nights)
    }

    func names() async -> [String: String] {
        async let heart = HKSourceQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(.heartRate))).result(for: store)
        async let sleep = HKSourceQueryDescriptor(predicate: .categorySample(type: HKCategoryType(.sleepAnalysis))).result(for: store)
        let found = ((try? await heart) ?? []) + ((try? await sleep) ?? [])
        return Dictionary(found.map { ($0.bundleIdentifier, $0.name) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Queries

    private func quantities(_ type: HKQuantityTypeIdentifier, _ days: DateInterval) async -> [HKQuantitySample] {
        let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(type), predicate: HKQuery.predicateForSamples(withStart: days.start, end: days.end))], sortDescriptors: [SortDescriptor(\.startDate)])
        return (try? await query.result(for: store)) ?? []
    }

    /// The last value of each day and device.
    private func daily(_ type: HKQuantityTypeIdentifier, _ unit: HKUnit, _ vital: Vital, _ days: DateInterval) async -> [Reading] {
        await quantities(type, days).map { Reading(vital: vital, source: Self.source($0), day: Calendar.current.startOfDay(for: $0.startDate), value: $0.quantity.doubleValue(for: unit)) }
    }

    /// Breaths are measured during sleep. The average of a night belongs to the morning.
    private func breaths(_ days: DateInterval) async -> [Reading] {
        let calendar = Calendar.current, unit = HKUnit.count().unitDivided(by: .minute())
        struct Key: Hashable { var source: DataSource, day: Date }
        return Dictionary(grouping: await quantities(.respiratoryRate, days)) { Key(source: Self.source($0), day: calendar.startOfDay(for: $0.startDate.addingTimeInterval(12 * 3_600))) }.map { key, samples in
            Reading(vital: .respiratoryRate, source: key.source, day: key.day, value: samples.map { $0.quantity.doubleValue(for: unit) }.reduce(0, +) / Double(samples.count))
        }
    }

    /// Apple measures SDNN. It is never compared with the RMSSD of a strap.
    private func mornings(_ days: DateInterval) async -> [Reading] {
        let window = DateInterval(start: days.start.addingTimeInterval(-86_400), end: days.end)
        return Dictionary(grouping: await quantities(.heartRateVariabilitySDNN, window), by: Self.source).flatMap { source, samples in
            HealthBridge.mornings(samples.map { ($0.startDate, $0.quantity.doubleValue(for: .secondUnit(with: .milli))) }, in: days).map {
                Reading(vital: .hrvSDNN, source: source, day: $0.date, value: $0.value)
            }
        }
    }

    private func sleepReadings(_ days: DateInterval) async -> [Reading] {
        let calendar = Calendar.current
        return await asleep(days).flatMap { source, records in
            HealthBridge.nightlyHours(records, calendar: calendar).compactMap { night in
                calendar.date(byAdding: .day, value: 1, to: night.date).map { Reading(vital: .sleepHours, source: source, day: $0, value: night.value) }
            }
        }
    }

    private func asleep(_ days: DateInterval) async -> [DataSource: [DateInterval]] {
        let window = HKQuery.predicateForSamples(withStart: days.start.addingTimeInterval(-86_400), end: days.end)
        let stages = HKCategoryValueSleepAnalysis.predicateForSamples(equalTo: HKCategoryValueSleepAnalysis.allAsleepValues)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [window, stages]))], sortDescriptors: [])
        return Dictionary(grouping: (try? await query.result(for: store)) ?? [], by: Self.source).mapValues { $0.map { DateInterval(start: $0.startDate, end: $0.endDate) } }
    }

    func workouts(in period: DateInterval) async -> [RecordedSession] {
        let query = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForSamples(withStart: period.start, end: period.end))], sortDescriptors: [SortDescriptor(\.startDate)])
        return ((try? await query.result(for: store)) ?? []).filter { $0.sourceRevision.source != .default() }.map { workout in
            let discipline = Self.discipline(workout.workoutActivityType)
            func total(_ type: HKQuantityTypeIdentifier, _ unit: HKUnit) -> Double? { workout.statistics(for: HKQuantityType(type))?.sumQuantity()?.doubleValue(for: unit) }
            let distance: HKQuantityTypeIdentifier? = switch discipline { case .running: .distanceWalkingRunning; case .swimming: .distanceSwimming; case .cycling: .distanceCycling; default: nil }
            return RecordedSession(id: workout.uuid, type: discipline.map(History.workoutType) ?? "other", source: Self.source(workout), start: workout.startDate, end: workout.endDate,
                                   energyKcal: total(.activeEnergyBurned, .kilocalorie()), distanceKm: distance.flatMap { total($0, .meterUnit(with: .kilo)) }, discipline: discipline)
        }
    }

    /// Nil for everything Atlas has no page for, such as a walk.
    static func discipline(_ type: HKWorkoutActivityType) -> Discipline? {
        switch type {
        case .running: .running
        case .swimming: .swimming
        case .cycling: .cycling
        case .climbing: .bouldering
        case .traditionalStrengthTraining, .functionalStrengthTraining: .lifting
        case .swimBikeRun: .triathlon
        default: nil
        }
    }

    // MARK: - Devices

    static func source(_ sample: HKSample) -> DataSource {
        if sample.metadata?[HKMetadataKeyWasUserEntered] as? Bool == true { return .manual }
        return DataSource(bundleID: sample.sourceRevision.source.bundleIdentifier, product: sample.sourceRevision.productType)
    }

    /// A watch and a phone both measure a run, and a strap and a watch both read the heart. One of them is used, so nothing is doubled.
    private static func oneSource(_ samples: [HKQuantitySample]) -> [HKQuantitySample] {
        let groups = Dictionary(grouping: samples, by: source)
        return groups[.appleWatch] ?? groups.max { $0.value.count < $1.value.count }?.value ?? []
    }
}
