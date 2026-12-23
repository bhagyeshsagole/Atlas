import Foundation
import HealthKit
import Testing
@testable import Atlas

@Suite("F-292 and F-294 Health data rules")
struct HealthBridgeParityTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func time(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute)))
    }

    private func record(_ start: Date, _ end: Date) -> DateInterval { DateInterval(start: start, end: end) }

    // MARK: Sleep

    @Test("A night that crosses midnight and a month end keeps all its hours")
    func wholeNight() throws {
        let nights = HealthBridge.nightlyHours([record(try time(8, 31, 22, 30), try time(9, 1, 6, 30))], calendar: calendar)
        #expect(nights.map(\.date) == [try time(8, 31, 0)])
        #expect(nights.map(\.value) == [8])
    }

    @Test("Phone and watch records of one night count once")
    func overlappingDevices() throws {
        let window = try #require(HealthBridge.night(startingOn: time(9, 1, 0), calendar: calendar))
        let records = [record(try time(9, 1, 23), try time(9, 2, 7)), record(try time(9, 1, 23, 30), try time(9, 2, 1)),
                       record(try time(9, 2, 0), try time(9, 2, 7, 30)), record(try time(9, 2, 9), try time(9, 2, 9, 30))]
        #expect(HealthBridge.asleep(records.reversed(), during: window) == 9 * 3600)
    }

    @Test("Sleep across noon is shared between both nights without adding hours")
    func daySleeper() throws {
        let nights = HealthBridge.nightlyHours([record(try time(9, 2, 9), try time(9, 2, 15))], calendar: calendar)
        #expect(nights.map(\.date) == [try time(9, 1, 0), try time(9, 2, 0)])
        #expect(nights.map(\.value) == [3, 3])
    }

    @Test("Clock changes make a night 25 or 23 hours long", arguments: [(10, 31, 25.0), (3, 7, 23.0)])
    func clockChange(month: Int, day: Int, hours: Double) throws {
        let night = try #require(HealthBridge.night(startingOn: time(month, day, 0), calendar: calendar))
        #expect(night.duration == hours * 3600)
        let nights = HealthBridge.nightlyHours([night], calendar: calendar)
        #expect(nights.map(\.value) == [hours])
    }

    @Test("A night without records has no value")
    func missingNight() throws {
        #expect(HealthBridge.nightlyHours([], calendar: calendar).isEmpty)
        let instant = try time(9, 1, 23)
        #expect(HealthBridge.nightlyHours([record(instant, instant)], calendar: calendar).isEmpty)
    }

    // MARK: Runs

    private func stretches(_ count: Int, meters: Double, seconds: Double, from start: Date) -> [HealthBridge.Stretch] {
        (0..<count).map {
            .init(start: start.addingTimeInterval(Double($0) * seconds),
                  end: start.addingTimeInterval(Double($0 + 1) * seconds), meters: meters)
        }
    }

    @Test("Splits stay on each kilometer when records don't line up with it")
    func splits() {
        let start = Date(timeIntervalSince1970: 0)
        // 300 meters every 90 seconds is 5:00 per kilometer.
        let splits = HealthBridge.splits(stretches(35, meters: 300, seconds: 90, from: start).shuffled(), from: start)
        #expect(splits.map(\.km) == Array(1...10))
        #expect(splits.allSatisfy { $0.paceSecPerKm == 300 })
    }

    @Test("A single long record gives no split times")
    func unknownSplits() {
        let start = Date(timeIntervalSince1970: 0)
        #expect(HealthBridge.splits(stretches(1, meters: 5000, seconds: 1500, from: start), from: start).isEmpty)
        #expect(HealthBridge.splits(stretches(9, meters: 100, seconds: 30, from: start), from: start).isEmpty)
    }

    @Test("Recorded climb wins over flights, and no source gives no value")
    func elevation() {
        let climb = HKQuantity(unit: .meterUnit(with: .centi), doubleValue: 8_650)
        #expect(HealthBridge.elevationGain(recorded: climb, flights: 4) == 86.5)
        #expect(HealthBridge.elevationGain(recorded: nil, flights: 4) == 12)
        #expect(HealthBridge.elevationGain(recorded: nil, flights: 0) == nil)
        #expect(HealthBridge.elevationGain(recorded: nil, flights: nil) == nil)
        #expect(HealthBridge.elevationGain(recorded: HKQuantity(unit: .second(), doubleValue: 5), flights: nil) == nil)
    }

    @MainActor
    @Test("The live run query accepts its predicates and reports the climb the watch recorded")
    func liveRun() async {
        let end = Date.now
        let run = HKWorkout(activityType: .running, start: end - 1500, end: end, workoutEvents: nil,
                            totalEnergyBurned: nil, totalDistance: HKQuantity(unit: .meter(), doubleValue: 5000),
                            metadata: [HKMetadataKeyElevationAscended: HKQuantity(unit: .meter(), doubleValue: 61)])
        let item = await HealthKitService.shared.buildFeedItem(from: run)
        #expect(item.runStats?.distanceKm == 5)
        #expect(item.runStats?.avgPaceSecPerKm == 300)
        #expect(item.runStats?.elevationGainM == 61)
    }

    @MainActor
    @Test("The live sleep query accepts every range and leaves out nights without data")
    func liveSleep() async {
        let nights = await HealthKitService.shared.fetchSleepTrend(days: 30)
        let year = await HealthKitService.shared.fetchSleepPeriodData(period: .year)
        #expect((nights + year).allSatisfy { $0.value > 0 })
        #expect(await HealthKitService.shared.fetchSleepTrend(days: 0).isEmpty)
    }

    // MARK: Nutrition

    @Test("A meal writes only the values it has, in the right units")
    func mealSamples() throws {
        let id = UUID()
        let eaten = Date(timeIntervalSince1970: 1_000)
        let samples = HealthBridge.samples(for: .init(id: id, loggedAt: eaten, calories: 640, protein: 42, carbohydrates: 0,
                                                      fat: .nan, sodiumMilligrams: 850))
        let values = Dictionary(uniqueKeysWithValues: samples.map { ($0.quantityType.identifier, $0) })
        #expect(Set(values.keys) == Set([HKQuantityTypeIdentifier.dietaryEnergyConsumed, .dietaryProtein, .dietarySodium].map(\.rawValue)))
        #expect(values[HKQuantityTypeIdentifier.dietaryEnergyConsumed.rawValue]?.quantity.doubleValue(for: .kilocalorie()) == 640)
        #expect(values[HKQuantityTypeIdentifier.dietarySodium.rawValue]?.quantity.doubleValue(for: .gram()) == 0.85)
        #expect(samples.allSatisfy { $0.startDate == eaten && $0.endDate == eaten })
        #expect(samples.allSatisfy { $0.metadata?[HealthBridge.mealKey] as? String == id.uuidString.lowercased() })
        #expect(samples.allSatisfy { sample in HealthBridge.nutritionTypes.contains { $0.rawValue == sample.quantityType.identifier } })
    }

    @Test("Saving a meal again replaces its samples, and two meals never collide")
    func mealIdentity() throws {
        func key(_ sample: HKQuantitySample) -> String? { sample.metadata?[HKMetadataKeySyncIdentifier] as? String }
        func version(_ sample: HKQuantitySample) -> Int? { sample.metadata?[HKMetadataKeySyncVersion] as? Int }
        let meal = HealthBridge.Meal(id: UUID(), loggedAt: .now, calories: 500, protein: 30)
        let first = HealthBridge.samples(for: meal, savedAt: Date(timeIntervalSince1970: 100))
        let second = HealthBridge.samples(for: meal, savedAt: Date(timeIntervalSince1970: 101))
        #expect(first.map(key) == second.map(key))
        #expect(Set(first.compactMap(key)).count == 2)
        #expect(try #require(version(second[0])) > #require(version(first[0])))
        let other = HealthBridge.samples(for: .init(id: UUID(), loggedAt: .now, calories: 500))
        #expect(Set(other.compactMap(key)).isDisjoint(with: first.compactMap(key)))
    }

    @Test("Imported workout types keep their stored names")
    func categories() {
        #expect(HealthBridge.category(of: .running) == ("run", "long_run"))
        #expect(HealthBridge.category(of: .swimming) == ("swim", nil))
        for type in [HKWorkoutActivityType.traditionalStrengthTraining, .functionalStrengthTraining, .highIntensityIntervalTraining] {
            #expect(HealthBridge.category(of: type) == ("lift", nil))
        }
        #expect(HealthBridge.category(of: .climbing) == ("other", nil))
    }
}
