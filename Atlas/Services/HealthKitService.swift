import OSLog
import Foundation
import HealthKit
import UIKit

// MARK: - HealthKitService

@MainActor
final class HealthKitService {

    static let shared = HealthKitService()
    private let store = HKHealthStore()

    // All types we read
    private let readTypes: Set<HKObjectType> = {
        var types: Set<HKObjectType> = []
        let quantityIDs: [HKQuantityTypeIdentifier] = [
            .heartRate,
            .restingHeartRate,
            .heartRateVariabilitySDNN,
            .vo2Max,
            .stepCount,
            .activeEnergyBurned,
            .distanceWalkingRunning,
            .runningSpeed,
            .runningPower,
            .bodyMass,
            .height,
            .respiratoryRate
        ]
        for id in quantityIDs {
            if let t = HKQuantityType.quantityType(forIdentifier: id) { types.insert(t) }
        }
        if let sleep = HKObjectType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        types.insert(HKObjectType.workoutType())
        // For the colors, the rankings and safe weight goals.
        types.insert(HKCharacteristicType(.biologicalSex))
        types.insert(HKCharacteristicType(.dateOfBirth))
        return types
    }()

    private let nutritionShareTypes = Set<HKSampleType>(HealthBridge.nutritionTypes.map { HKQuantityType($0) })

    private init() {}

    // MARK: - Authorization

    var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

    /// Request read authorization. Safe to call multiple times — iOS deduplicates.
    func requestAuthorization() async throws {
        guard isAvailable else { return }
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    /// The permission sheet needs the app on screen. A shortcut that saves a meal in the background would
    /// otherwise wait for an answer nobody can give.
    func requestNutritionWriteAuthorization() async throws {
        guard isAvailable, UIApplication.shared.applicationState == .active else { return }
        try await store.requestAuthorization(toShare: nutritionShareTypes, read: [])
    }

    func writeNutrition(
        foodLogId: UUID, loggedAt: Date, calories: Int?, proteinG: Double?,
        carbsG: Double?, fatG: Double?, fiberG: Double?, sugarG: Double?, sodiumMg: Double?
    ) async throws {
        guard isAvailable else { return }
        let meal = HealthBridge.Meal(
            id: foodLogId, loggedAt: loggedAt, calories: calories.map(Double.init), protein: proteinG,
            carbohydrates: carbsG, fat: fatG, fiber: fiberG, sugar: sugarG, sodiumMilligrams: sodiumMg
        )
        // Health rejects the whole save if it includes a type the athlete turned off.
        let samples = HealthBridge.samples(for: meal).filter { canShare($0.quantityType) }
        if !samples.isEmpty { try await store.save(samples) }
    }

    func deleteNutrition(foodLogId: UUID) async throws {
        guard isAvailable else { return }
        let predicate = HKQuery.predicateForObjects(
            withMetadataKey: HealthBridge.mealKey,
            allowedValues: [foodLogId.uuidString.lowercased()]
        )
        var failure: (any Error)?
        for type in nutritionShareTypes where canShare(type) {
            do { try await store.deleteObjects(of: type, predicate: predicate) }
            catch { failure = error }
        }
        if let failure { throw failure }
    }

    private func canShare(_ type: HKObjectType) -> Bool {
        store.authorizationStatus(for: type) == .sharingAuthorized
    }

    /// Returns true if the user has granted at least workout read access.
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        store.authorizationStatus(for: type)
    }

    // MARK: - Today's Health Metrics

    func fetchTodayMetrics() async -> HealthMetrics {
        let calendar = Calendar.current
        let now = Date()
        let startOfDay = calendar.startOfDay(for: now)

        AppLogger.health.debug("[HealthKit] fetchTodayMetrics — querying from \(startOfDay, privacy: .private)")

        async let rhr    = fetchLatestQuantity(.restingHeartRate, unit: .count().unitDivided(by: .minute()), start: startOfDay)
        async let hrv    = fetchRecoveryHRV(for: now)
        async let steps  = fetchSumQuantity(.stepCount, unit: .count(), start: startOfDay)
        async let sleep  = fetchSleepHours(for: now)

        let (rhrVal, hrvVal, stepsVal, sleepVal) = await (rhr, hrv, steps, sleep)

        AppLogger.health.debug("[HealthKit] RHR: \(rhrVal.map { String(format: "%.0f bpm", $0) } ?? "nil", privacy: .private)")
        AppLogger.health.debug("[HealthKit] HRV recovery snapshot: \(hrvVal.map { String(format: "%.1f ms", $0) } ?? "nil", privacy: .private)")
        AppLogger.health.debug("[HealthKit] Steps: \(stepsVal.map { String(format: "%.0f", $0) } ?? "nil", privacy: .private)")
        AppLogger.health.debug("[HealthKit] Sleep: \(sleepVal.map { String(format: "%.2f hrs", $0) } ?? "nil", privacy: .private)")

        let sleepQuality: HealthMetrics.SleepQuality? = sleepVal.map {
            switch $0 {
            case ..<6: return .poor
            case 6..<7: return .fair
            default: return .good
            }
        }

        return HealthMetrics(
            date: now,
            restingHeartRate: rhrVal,
            hrvMS: hrvVal,
            sleepHours: sleepVal,
            sleepQuality: sleepQuality,
            steps: stepsVal.map(Int.init),
            readinessScore: .computeSimple(hrv: hrvVal, rhr: rhrVal, sleepHours: sleepVal)
        )
    }

    // MARK: - Fetch Recent Workouts (last N days)

    func fetchRecentWorkouts(days: Int = 7) async -> [HKWorkoutSummary] {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        return await fetchWorkouts(from: start)
    }

    // MARK: - Paginated Feed Fetch (newest-first, 20 at a time)
    // Returns WorkoutFeedItems directly so the History tab needs no Supabase sync.

    func fetchFeedPage(before anchor: Date?, limit: Int = 20) async -> [WorkoutFeedItem] {
        let end = anchor ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: .distantPast, end: end)
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

        let rawWorkouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: limit,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error {
                    ErrorMonitoring.capture(error, feature: "health", operation: "fetch_feed_page")
                }
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }

        var items: [WorkoutFeedItem] = []
        for workout in rawWorkouts {
            let item = await buildFeedItem(from: workout)
            items.append(item)
        }
        return items
    }

    /// Build a WorkoutFeedItem from an HKWorkout, querying run stats on-demand.
    func buildFeedItem(from workout: HKWorkout) async -> WorkoutFeedItem {
        let calories = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())

        var runStats: RunStats? = nil
        if workout.workoutActivityType == .running {
            if let details = await fetchRunDetails(for: workout) {
                runStats = RunStats(
                    distanceKm: details.distanceKm,
                    avgPaceSecPerKm: details.avgPaceSecPerKm,
                    avgHeartRate: details.avgHeartRate.map(Int.init),
                    elevationGainM: details.elevationGainM
                )
            }
        }

        let workoutType = hkWorkoutTypeString(workout.workoutActivityType)
        let title = hkWorkoutTitle(workout.workoutActivityType)

        return WorkoutFeedItem(
            id: workout.uuid,
            workoutType: workoutType,
            workoutSubtype: nil,
            title: title,
            startedAt: workout.startDate,
            endedAt: workout.endDate,
            durationSeconds: Int(workout.duration),
            caloriesBurned: calories,
            source: .healthKit,
            runStats: runStats,
            liftStats: nil,
            notes: nil,
            appleHealthId: nil
        )
    }

    // MARK: - Workouts in Month (for Progress calendar)

    func fetchWorkouts(inMonth month: Date) async -> [WorkoutFeedItem] {
        let calendar = Calendar.current
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: month)),
              let end = calendar.date(byAdding: .month, value: 1, to: start) else { return [] }

        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)

        let rawWorkouts: [HKWorkout] = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error {
                    ErrorMonitoring.capture(error, feature: "health", operation: "fetch_month_workouts")
                }
                continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
            }
            store.execute(query)
        }

        // For calendar we only need basic info — skip run stats query for perf
        return rawWorkouts.map { workout in
            WorkoutFeedItem(
                id: workout.uuid,
                workoutType: hkWorkoutTypeString(workout.workoutActivityType),
                workoutSubtype: nil,
                title: hkWorkoutTitle(workout.workoutActivityType),
                startedAt: workout.startDate,
                endedAt: workout.endDate,
                durationSeconds: Int(workout.duration),
                caloriesBurned: nil,
                source: .healthKit,
                runStats: nil,
                liftStats: nil,
                notes: nil,
                appleHealthId: nil
            )
        }
    }

    // MARK: - HK type → app string helpers

    func hkWorkoutTypeString(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining,
             .crossTraining, .highIntensityIntervalTraining:
            return "lift"
        case .running:
            return "run"
        case .swimming:
            return "swim"
        case .cycling:
            return "cycle"
        case .climbing:
            return "climb"
        case .yoga:
            return "yoga"
        case .hiking:
            return "hike"
        case .walking:
            return "walk"
        default:
            return "other"
        }
    }

    func hkWorkoutTitle(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining: return "Strength Training"
        case .functionalStrengthTraining:  return "Functional Training"
        case .coreTraining:                return "Core Training"
        case .crossTraining:               return "Cross Training"
        case .highIntensityIntervalTraining: return "HIIT"
        case .running:                     return "Run"
        case .swimming:                    return "Swim"
        case .cycling:                     return "Cycling"
        case .climbing:                    return "Rock Climbing"
        case .yoga:                        return "Yoga"
        case .hiking:                      return "Hiking"
        case .walking:                     return "Walk"
        case .rowing:                      return "Rowing"
        case .elliptical:                  return "Elliptical"
        case .stairClimbing:               return "Stair Climbing"
        case .pilates:                     return "Pilates"
        case .dance:                       return "Dance"
        case .boxing:                      return "Boxing"
        case .martialArts:                 return "Martial Arts"
        default:                           return "Workout"
        }
    }

    // MARK: - Fetch All Workouts (from optional start date; nil = all time)
    // Returns raw HKWorkout objects so the caller can control paging and progress reporting.

    func fetchRawWorkouts(from startDate: Date?) async -> [HKWorkout] {
        do {
            return try await workouts(since: startDate)
        } catch {
            ErrorMonitoring.capture(error, feature: "health", operation: "fetch_raw_workouts")
            return []
        }
    }

    /// Throws when Health can't be read, for callers that must not mistake that for no workouts.
    func workouts(since startDate: Date?) async throws -> [HKWorkout] {
        let predicate: NSPredicate? = startDate.map {
            HKQuery.predicateForSamples(withStart: $0, end: Date())
        }
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: true)

        return try await withCheckedThrowingContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKObjectType.workoutType(),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: (samples as? [HKWorkout]) ?? [])
                }
            }
            store.execute(query)
        }
    }

    // Build summaries from raw workouts, used during full historical sync
    func buildSummaries(from workouts: [HKWorkout]) async -> [HKWorkoutSummary] {
        var summaries: [HKWorkoutSummary] = []
        for workout in workouts {
            let summary = await buildSummary(from: workout)
            summaries.append(summary)
        }
        return summaries
    }

    private func fetchWorkouts(from startDate: Date) async -> [HKWorkoutSummary] {
        let rawWorkouts = await fetchRawWorkouts(from: startDate)
        return await buildSummaries(from: rawWorkouts)
    }

    // MARK: - Build Workout Summary

    private func buildSummary(from workout: HKWorkout) async -> HKWorkoutSummary {
        let calories = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
            .sumQuantity()?.doubleValue(for: .kilocalorie())

        var runDetails: HKRunDetails? = nil
        if workout.workoutActivityType == .running {
            runDetails = await fetchRunDetails(for: workout)
        }

        return HKWorkoutSummary(
            hkUUID: workout.uuid,
            workoutType: workout.workoutActivityType,
            startDate: workout.startDate,
            endDate: workout.endDate,
            durationSeconds: workout.duration,
            activeCalories: calories,
            runDetails: runDetails
        )
    }

    // MARK: - Run Details

    private func fetchRunDetails(for workout: HKWorkout) async -> HKRunDetails? {
        // First try embedded statistics (available for workouts recorded with statistics)
        var distanceM = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?
            .sumQuantity()?.doubleValue(for: .meter()) ?? 0

        // Fallback: query distance samples directly for the workout's time range
        if distanceM == 0 {
            distanceM = await fetchDistanceMeters(for: workout)
        }

        guard distanceM > 0 else { return nil }

        let distanceKm = distanceM / 1000.0
        let durationSec = workout.duration
        let avgPace = distanceKm > 0 ? Int(durationSec / distanceKm) : nil

        async let hrData     = fetchHeartRateStats(for: workout)
        async let elevation  = fetchElevation(for: workout)
        async let splits     = buildKmSplits(for: workout)

        let (hr, elevM, kmSplits) = await (hrData, elevation, splits)

        return HKRunDetails(
            distanceKm: distanceKm,
            avgPaceSecPerKm: avgPace,
            avgHeartRate: hr.avg,
            maxHeartRate: hr.max,
            elevationGainM: elevM,
            splits: kmSplits
        )
    }

    // MARK: - Distance Fallback Query

    private func fetchDistanceMeters(for workout: HKWorkout) async -> Double {
        let type = HKQuantityType(.distanceWalkingRunning)
        let predicate = HKQuery.predicateForSamples(
            withStart: workout.startDate, end: workout.endDate
        )
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, stats, _ in
                let value = stats?.sumQuantity()?.doubleValue(for: .meter()) ?? 0
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    // MARK: - Avg HR for a linked workout (by HealthKit UUID)

    /// Looks up the HealthKit workout by UUID and returns its average heart rate.
    /// Used to surface HR on Atlas workouts once they're merged with Health.
    func avgHeartRate(forWorkoutUUID uuidString: String) async -> Int? {
        guard let uuid = UUID(uuidString: uuidString) else { return nil }
        let predicate = HKQuery.predicateForObjects(with: [uuid])
        let workout: HKWorkout? = await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: .workoutType(),
                predicate: predicate,
                limit: 1,
                sortDescriptors: nil
            ) { _, samples, _ in
                continuation.resume(returning: samples?.first as? HKWorkout)
            }
            store.execute(query)
        }
        guard let workout else { return nil }
        let hr = await fetchHeartRateStats(for: workout)
        return hr.avg.map { Int($0.rounded()) }
    }

    // MARK: - Heart Rate Stats for a Workout

    private func fetchHeartRateStats(for workout: HKWorkout) async -> (avg: Double?, max: Double?) {
        let type = HKQuantityType(.heartRate)
        let predicate = HKQuery.predicateForSamples(
            withStart: workout.startDate, end: workout.endDate
        )
        let unit = HKUnit.count().unitDivided(by: .minute())

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: [.discreteAverage, .discreteMax]
            ) { _, stats, _ in
                let avg = stats?.averageQuantity()?.doubleValue(for: unit)
                let max = stats?.maximumQuantity()?.doubleValue(for: unit)
                continuation.resume(returning: (avg, max))
            }
            store.execute(query)
        }
    }

    // MARK: - Elevation

    private func fetchElevation(for workout: HKWorkout) async -> Double? {
        let recorded = workout.metadata?[HKMetadataKeyElevationAscended] as? HKQuantity
        if let gain = HealthBridge.elevationGain(recorded: recorded, flights: nil) { return gain }
        let predicate = HKQuery.predicateForSamples(
            withStart: workout.startDate, end: workout.endDate
        )
        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: HKQuantityType(.flightsClimbed),
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, stats, _ in
                let flights = stats?.sumQuantity()?.doubleValue(for: .count())
                continuation.resume(returning: HealthBridge.elevationGain(recorded: nil, flights: flights))
            }
            store.execute(query)
        }
    }

    // MARK: - Km Splits

    private func buildKmSplits(for workout: HKWorkout) async -> [KmSplit] {
        var samples = await distanceSamples(matching: HKQuery.predicateForObjects(from: workout))
        if samples.isEmpty {
            // Some apps don't attach samples. Stay with one source, because a phone
            // and a watch on the same run would count every meter twice.
            samples = await distanceSamples(matching: HKQuery.predicateForSamples(
                withStart: workout.startDate, end: workout.endDate, options: .strictStartDate
            )).filter { $0.sourceRevision.source == workout.sourceRevision.source }
        }
        return HealthBridge.splits(samples.map {
            .init(start: $0.startDate, end: $0.endDate, meters: $0.quantity.doubleValue(for: .meter()))
        }, from: workout.startDate)
    }

    private func distanceSamples(matching predicate: NSPredicate) async -> [HKQuantitySample] {
        await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKQuantityType(.distanceWalkingRunning),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, _ in
                continuation.resume(returning: (samples as? [HKQuantitySample]) ?? [])
            }
            store.execute(query)
        }
    }

    // MARK: - Sleep

    /// Sleep from noon on the previous day until `date`. Ending at the current time
    /// includes a nap that was recorded later in the day.
    func fetchSleepHours(for date: Date) async -> Double? {
        let calendar = Calendar.current
        guard let previous = calendar.date(byAdding: .day, value: -1, to: date),
              let start = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: previous),
              start < date else { return nil }
        let window = DateInterval(start: start, end: date)
        let seconds = HealthBridge.asleep(await asleepRecords(during: window), during: window)
        return seconds > 0 ? seconds / 3600 : nil
    }

    /// Asleep stages only. Awake and in-bed records are left out.
    private func asleepRecords(during window: DateInterval) async -> [DateInterval] {
        let predicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: HKCategoryType(.sleepAnalysis),
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, _ in
                let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
                continuation.resume(returning: (samples as? [HKCategorySample] ?? [])
                    .filter { asleep.contains($0.value) }
                    .map { DateInterval(start: $0.startDate, end: $0.endDate) })
            }
            store.execute(query)
        }
    }

    /// One query for the whole range, then one value per night.
    private func sleepByNight(from first: Date, through last: Date) async -> [(date: Date, value: Double)] {
        guard let start = HealthBridge.night(startingOn: first)?.start,
              let end = HealthBridge.night(startingOn: last)?.end else { return [] }
        let range = DateInterval(start: start, end: end)
        return HealthBridge.nightlyHours(await asleepRecords(during: range))
            .filter { $0.date >= first && $0.date <= last }
    }

    // MARK: - Generic Quantity Helpers

    private func fetchLatestQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())
        let sortDescriptor = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: 1,
                sortDescriptors: [sortDescriptor]
            ) { _, samples, error in
                if let error {
                    ErrorMonitoring.capture(error, feature: "health", operation: "fetch_latest_quantity")
                }
                AppLogger.health.debug("[HealthKit] \(identifier.rawValue, privacy: .public) query returned: \(samples?.count ?? 0, privacy: .private) samples, error: \(error?.localizedDescription ?? "none", privacy: .private)")
                let value = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit)
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    /// HRV is only useful for readiness when measured under consistent low-stress
    /// conditions. Prefer the median overnight/morning SDNN sample and ignore later
    /// daytime drops caused by posture, food, caffeine, movement, heat, and stress.
    private func fetchRecoveryHRV(for date: Date) async -> Double? {
        await fetchMedianQuantity(
            .heartRateVariabilitySDNN,
            unit: .secondUnit(with: .milli),
            window: recoverySignalWindow(endingOn: date)
        )
    }

    private func recoverySignalWindow(endingOn date: Date) -> (start: Date, end: Date) {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: date)
        let previousDay = cal.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
        let start = cal.date(bySettingHour: 18, minute: 0, second: 0, of: previousDay) ?? previousDay
        let morningCutoff = cal.date(bySettingHour: 11, minute: 0, second: 0, of: dayStart) ?? date
        return (start, min(date, morningCutoff))
    }

    private func fetchMedianQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        window: (start: Date, end: Date)
    ) async -> Double? {
        guard window.end > window.start,
              let type = HKQuantityType.quantityType(forIdentifier: identifier)
        else { return nil }

        let predicate = HKQuery.predicateForSamples(withStart: window.start, end: window.end)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(
                sampleType: type,
                predicate: predicate,
                limit: HKObjectQueryNoLimit,
                sortDescriptors: nil
            ) { _, samples, error in
                if let error {
                    ErrorMonitoring.capture(error, feature: "health", operation: "fetch_recovery_quantity")
                }
                let values = (samples as? [HKQuantitySample])?
                    .map { $0.quantity.doubleValue(for: unit) }
                    .filter { $0 > 0 }
                    .sorted() ?? []
                AppLogger.health.debug("[HealthKit] \(identifier.rawValue, privacy: .public) recovery-window query returned: \(values.count, privacy: .private) samples, error: \(error?.localizedDescription ?? "none", privacy: .private)")
                continuation.resume(returning: Self.median(values))
            }
            store.execute(query)
        }
    }

    nonisolated private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let mid = values.count / 2
        if values.count.isMultiple(of: 2) {
            return (values[mid - 1] + values[mid]) / 2
        }
        return values[mid]
    }

    private func fetchSumQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: Date())

        return await withCheckedContinuation { continuation in
            let query = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, stats, error in
                if let error {
                    ErrorMonitoring.capture(error, feature: "health", operation: "fetch_sum_quantity")
                }
                let value = stats?.sumQuantity()?.doubleValue(for: unit)
                AppLogger.health.debug("[HealthKit] \(identifier.rawValue, privacy: .public) sum query returned: \(value.map { String(format: "%.0f", $0) } ?? "nil", privacy: .private), error: \(error?.localizedDescription ?? "none", privacy: .private)")
                continuation.resume(returning: value)
            }
            store.execute(query)
        }
    }

    // MARK: - Trend History (7-day daily values for sparklines)

    /// The newest sample of each of the last `days` calendar days, oldest first.
    func fetchDailyTrend(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        days: Int = 7
    ) async -> [(date: Date, value: Double)] {
        await fetchDailyData(identifier: identifier, unit: unit, in: Self.last(days), isCumulative: false)
    }

    /// The last `days` calendar days with today.
    private static func last(_ days: Int, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: .now)
        let start = calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
        return DateInterval(start: start, end: max(start, calendar.date(byAdding: .day, value: 1, to: today) ?? .now))
    }

    /// Returns N-day daily sleep hours (one per night), oldest first.
    /// Each night's window is noon-of-day → noon-of-(day+1), capturing the full
    /// ~10pm-6am sleep period without cutting it off at midnight.
    func fetchSleepTrend(days: Int = 7) async -> [(date: Date, value: Double)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        guard days > 0, let first = calendar.date(byAdding: .day, value: 1 - days, to: today) else { return [] }
        return await sleepByNight(from: first, through: today)
    }

    /// Returns 7-day daily step totals, oldest first.
    func fetchStepsTrend(days: Int = 7) async -> [(date: Date, value: Double)] {
        await fetchDailyData(identifier: .stepCount, unit: .count(), in: Self.last(days), isCumulative: true)
    }

    /// Returns 7-day daily active-calorie totals.
    func fetchActiveCalsTrend(days: Int = 7) async -> [(date: Date, value: Double)] {
        await fetchDailyData(identifier: .activeEnergyBurned, unit: .kilocalorie(), in: Self.last(days), isCumulative: true)
    }

    /// Fetch latest single value (any time, not just today) — for body mass, VO2 max, respiratory rate.
    func fetchLatestValue(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: cutoff, end: Date())
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierStartDate, ascending: false)

        return await withCheckedContinuation { cont in
            let q = HKSampleQuery(
                sampleType: type, predicate: predicate, limit: 1, sortDescriptors: [sort]
            ) { _, samples, _ in
                let v = (samples?.first as? HKQuantitySample)?.quantity.doubleValue(for: unit)
                cont.resume(returning: v)
            }
            store.execute(q)
        }
    }

    /// 30-day body mass trend: returns (date, kg) pairs for sparkline.
    func fetchBodyMassTrend(days: Int = 30) async -> [(date: Date, value: Double)] {
        await fetchDailyTrend(.bodyMass, unit: .gramUnit(with: .kilo), days: days)
    }

    /// N-day HRV trend (ms), oldest first. Used by RecoveryDetailScreen.
    func fetchHRVTrend(days: Int = 30) async -> [(date: Date, value: Double)] {
        await morningHRV(in: Self.last(days))
    }

    // MARK: - Any period

    /// The median of each night and morning in milliseconds, from one query, oldest first.
    func morningHRV(in days: DateInterval) async -> [(date: Date, value: Double)] {
        // The first morning begins at 18:00 on the day before.
        let predicate = HKQuery.predicateForSamples(withStart: days.start.addingTimeInterval(-24 * 3_600), end: days.end)
        let samples: [(Date, Double)] = await withCheckedContinuation { continuation in
            store.execute(HKSampleQuery(sampleType: HKQuantityType(.heartRateVariabilitySDNN), predicate: predicate,
                                        limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { ErrorMonitoring.capture(error, feature: "health", operation: "fetch_hrv_period") }
                continuation.resume(returning: (samples as? [HKQuantitySample] ?? []).map {
                    ($0.startDate, $0.quantity.doubleValue(for: .secondUnit(with: .milli)))
                })
            })
        }
        return HealthBridge.mornings(samples, in: days)
    }

    /// Hours of sleep for each night that began in the period, oldest first.
    func sleep(in days: DateInterval) async -> [(date: Date, value: Double)] {
        guard let last = Calendar.current.date(byAdding: .day, value: -1, to: days.end) else { return [] }
        return await sleepByNight(from: days.start, through: last)
    }

    /// The newest resting heart rate of each day, oldest first.
    func restingHeartRate(in days: DateInterval) async -> [(date: Date, value: Double)] {
        await fetchDailyData(identifier: .restingHeartRate, unit: .count().unitDivided(by: .minute()), in: days, isCumulative: false)
    }

    /// N-day resting heart rate trend (bpm), oldest first. Used by RecoveryDetailScreen.
    func fetchRHRTrend(days: Int = 30) async -> [(date: Date, value: Double)] {
        await fetchDailyTrend(.restingHeartRate, unit: .count().unitDivided(by: .minute()), days: days)
    }

    /// Fetch recent workout count + total active cals for the last N days.
    func fetchRecentWorkloadStats(days: Int = 7) async -> (workoutCount: Int, totalActiveCals: Double) {
        let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? Date()
        let workouts = await fetchRawWorkouts(from: start)
        let totalCals = workouts.reduce(0.0) { acc, w in
            acc + (w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0)
        }
        return (workouts.count, totalCals)
    }

    // MARK: - Multi-period data fetching for metric detail views

    enum TimePeriod { case day, week, month, year }

    /// Fetch (date, value) pairs appropriate for the given time period.
    /// - Day: hourly sums (or latest per hour) for today
    /// - Week: daily values for last 7 days
    /// - Month: daily values for last 30 days
    /// - Year: monthly values for last 12 months
    func fetchPeriodData(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        period: TimePeriod,
        isCumulative: Bool = false
    ) async -> [(date: Date, value: Double)] {
        let now = Date()
        switch period {
        case .day:
            return await fetchHourlyData(identifier: identifier, unit: unit, date: now, isCumulative: isCumulative)
        case .week:
            return await fetchDailyData(identifier: identifier, unit: unit, in: Self.last(7), isCumulative: isCumulative)
        case .month:
            return await fetchDailyData(identifier: identifier, unit: unit, in: Self.last(30), isCumulative: isCumulative)
        case .year:
            return await fetchMonthlyData(identifier: identifier, unit: unit, months: 12, isCumulative: isCumulative)
        }
    }

    private func fetchHourlyData(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        date: Date,
        isCumulative: Bool
    ) async -> [(date: Date, value: Double)] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: date)
        let endOfDay = cal.date(byAdding: .day, value: 1, to: startOfDay) ?? date
        let predicate = HKQuery.predicateForSamples(withStart: startOfDay, end: endOfDay)
        let options: HKStatisticsOptions = isCumulative ? .cumulativeSum : .mostRecent

        return await withCheckedContinuation { cont in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: options,
                anchorDate: startOfDay,
                intervalComponents: DateComponents(hour: 1)
            )
            query.initialResultsHandler = { _, results, _ in
                var output: [(Date, Double)] = []
                results?.enumerateStatistics(from: startOfDay, to: endOfDay) { stats, _ in
                    let v: Double?
                    if isCumulative {
                        v = stats.sumQuantity()?.doubleValue(for: unit)
                    } else {
                        v = stats.mostRecentQuantity()?.doubleValue(for: unit)
                    }
                    if let v { output.append((stats.startDate, v)) }
                }
                cont.resume(returning: output)
            }
            store.execute(query)
        }
    }

    private func fetchDailyData(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        in days: DateInterval,
        isCumulative: Bool
    ) async -> [(date: Date, value: Double)] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let (start, end) = (days.start, days.end)
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let options: HKStatisticsOptions = isCumulative ? .cumulativeSum : .mostRecent

        return await withCheckedContinuation { cont in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: options,
                anchorDate: start,
                intervalComponents: DateComponents(day: 1)
            )
            query.initialResultsHandler = { _, results, _ in
                var output: [(Date, Double)] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    let v: Double?
                    if isCumulative {
                        v = stats.sumQuantity()?.doubleValue(for: unit)
                    } else {
                        v = stats.mostRecentQuantity()?.doubleValue(for: unit)
                    }
                    if let v { output.append((stats.startDate, v)) }
                }
                cont.resume(returning: output)
            }
            store.execute(query)
        }
    }

    private func fetchMonthlyData(
        identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        months: Int,
        isCumulative: Bool
    ) async -> [(date: Date, value: Double)] {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return [] }
        let cal = Calendar.current
        let now = Date()
        guard
            let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now)),
            let start = cal.date(byAdding: .month, value: -(months - 1), to: monthStart),
            let end = cal.date(byAdding: .month, value: 1, to: monthStart)
        else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let options: HKStatisticsOptions = isCumulative ? .cumulativeSum : .mostRecent

        return await withCheckedContinuation { cont in
            let query = HKStatisticsCollectionQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: options,
                anchorDate: monthStart,
                intervalComponents: DateComponents(month: 1)
            )
            query.initialResultsHandler = { _, results, _ in
                var output: [(Date, Double)] = []
                results?.enumerateStatistics(from: start, to: end) { stats, _ in
                    let v: Double?
                    if isCumulative {
                        v = stats.sumQuantity()?.doubleValue(for: unit)
                    } else {
                        v = stats.mostRecentQuantity()?.doubleValue(for: unit)
                    }
                    if let v { output.append((stats.startDate, v)) }
                }
                cont.resume(returning: output)
            }
            store.execute(query)
        }
    }

    // Sleep multi-period (returns daily sleep hours)
    func fetchSleepPeriodData(period: TimePeriod) async -> [(date: Date, value: Double)] {
        switch period {
        case .day:
            // Return last night's sleep as a single bar
            if let h = await fetchSleepHours(for: Date()), h > 0 {
                return [(Calendar.current.startOfDay(for: Date()), h)]
            }
            return []
        case .week:
            return await fetchSleepTrend(days: 7)
        case .month:
            return await fetchSleepTrend(days: 30)
        case .year:
            // Monthly averages for last 12 months
            let cal = Calendar.current
            let today = cal.startOfDay(for: Date())
            guard let month = cal.dateInterval(of: .month, for: today)?.start,
                  let first = cal.date(byAdding: .month, value: -11, to: month) else { return [] }
            let nights = await sleepByNight(from: first, through: today)
            let months = Dictionary(grouping: nights) { cal.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }
            return months
                .map { ($0.key, $0.value.reduce(0) { $0 + $1.value } / Double($0.value.count)) }
                .sorted { $0.0 < $1.0 }
        }
    }

    // Bounded sum helper (with explicit end date)
    private func fetchSumQuantity(
        _ identifier: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async -> Double? {
        guard let type = HKQuantityType.quantityType(forIdentifier: identifier) else { return nil }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        return await withCheckedContinuation { cont in
            let q = HKStatisticsQuery(
                quantityType: type,
                quantitySamplePredicate: predicate,
                options: .cumulativeSum
            ) { _, stats, _ in
                cont.resume(returning: stats?.sumQuantity()?.doubleValue(for: unit))
            }
            store.execute(q)
        }
    }
}
