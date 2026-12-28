import Foundation
import Testing
@testable import Atlas

@Suite struct DeviceChangeTests {
    private let today = at(2026, 12, 20), garmin = DataSource.other("com.garmin.connect.mobile")

    private func readings(_ source: DataSource, _ days: ClosedRange<Int>, _ value: Double) -> [Reading] {
        days.map { Reading(vital: .restingHeartRate, source: source, day: today.days(-$0), value: value + Double($0 % 2)) }
    }

    private func daily(_ readings: [Reading], choice: DataSource? = nil) -> DailyVital { DailyVital(readings, of: .restingHeartRate, preferring: choice, asOf: today, calendar: chicago) }

    @Test func `A new watch takes over after three days without the old one`() {
        let old = readings(.appleWatch, 3...28, 50), new = readings(garmin, 0...2, 60)
        #expect(daily(old + new).primary == garmin)
        // One bad night with a borrowed watch changes nothing.
        #expect(daily(readings(.appleWatch, 1...28, 50) + readings(garmin, 0...0, 60)).primary == .appleWatch)
        #expect(daily(readings(.appleWatch, 2...28, 50) + readings(garmin, 0...1, 60)).primary == .appleWatch)
        // Nothing new was measured, so there is nothing to change to.
        #expect(daily(readings(.appleWatch, 9...28, 50)).primary == .appleWatch)
    }

    @Test func `A new watch is learned from the start and never looks like a bad night`() {
        let vital = daily(readings(.appleWatch, 3...28, 50) + readings(garmin, 0...2, 60))
        #expect(BodyResponse.of([vital], on: today, calendar: chicago) == .insufficientData(daysCollected: 2, required: 7))
    }

    @Test func `The person's choice holds for a week of silence`() {
        #expect(daily(readings(.appleWatch, 4...28, 50) + readings(.whoop, 0...28, 47), choice: .appleWatch).primary == .appleWatch)
        #expect(daily(readings(.appleWatch, 8...28, 50) + readings(.whoop, 0...28, 47), choice: .appleWatch).primary == .whoop)
    }

    @Test func `The pulse of a night needs thirty samples of one device`() {
        let night = Night(day: today, asleep: DateInterval(start: at(2026, 12, 19, 23), end: at(2026, 12, 20, 7)), hours: 7.5)
        func beats(_ source: DataSource, _ count: Int, _ rate: Double, from start: Date = at(2026, 12, 19, 23, 5)) -> [SleepingPulse.Beat] {
            (0..<count).map { .init(source: source, date: start.addingTimeInterval(Double($0) * 300), rate: rate) }
        }
        #expect(SleepingPulse.readings(beats(garmin, 29, 50), nights: [night]).isEmpty)
        let both = SleepingPulse.readings(beats(garmin, 60, 50) + beats(.appleWatch, 40, 58), nights: [night])
        #expect(both.map(\.value) == [50] && both.first?.source == garmin && both.first?.day == today)
        // The evening on the sofa isn't sleep.
        #expect(SleepingPulse.readings(beats(garmin, 60, 70, from: at(2026, 12, 19, 17)), nights: [night]).isEmpty)
    }

    @Test func `Hours without times say nothing about bedtimes`() {
        let nights = (0..<10).map { Night(day: today.days(-$0), asleep: DateInterval(start: today.days(-$0), duration: 0), hours: 7) }
        #expect(SleepBalance.of(nights, need: 8, asOf: today, calendar: chicago).value?.bedtimeSpread == nil)
        #expect(SleepBalance.of(nights, need: 8, asOf: today, calendar: chicago).value?.nights == 10)
    }
}

@MainActor
@Suite struct WearableDayTests {
    private func days(_ count: Int, _ vital: Vital, _ value: Double, from source: DataSource = .appleWatch) -> [Reading] {
        (0..<count).map { Reading(vital: vital, source: source, day: chicago.startOfDay(for: noon.addingTimeInterval(-Double($0) * 86_400)), value: value + Double($0 % 2)) }
    }

    private func strap(_ backend: MemoryBackend, _ count: Int = 30) async {
        await backend.seed("wearable_days", (0..<count).map {
            Tables.WearableDayRow(provider: "whoop", day: DayStamp(noon.addingTimeInterval(-Double($0) * 86_400), calendar: chicago), hrvRmssdMs: 70 + Double($0 % 3), restingHeartRate: 48, sleepHours: 7.4, respiratoryRate: 14, isCalibrating: false)
        })
    }

    @Test func `An Apple Watch and a WHOOP together give one value for each measurement`() async throws {
        let rig = Rig()
        await strap(rig.backend)
        let watch = days(30, .hrvSDNN, 45) + days(30, .restingHeartRate, 52) + days(30, .sleepHours, 7) + days(30, .respiratoryRate, 15)
        let stores = rig.stores(MemoryHealth(readings: watch))
        await stores.recovery.load()
        let body = try #require(stores.recovery.body.value)
        #expect(body.parts.map(\.sign) == [.hrv, .restingPulse, .breathing])
        #expect(body.parts[0].source == .whoop)
        // Both measured every night, so the strap leads, and each value is one that a device wrote.
        #expect(body.parts[1].value == 48 && stores.recovery.vitals[.sleepHours]?.days.last?.value == 7.4)
        stores.recovery.choose(.appleWatch, for: .restingHeartRate)
        #expect(stores.recovery.body.value?.parts[1].value == 52)
    }

    @Test func `One workout from two devices counts once`() async {
        let rig = Rig(), start = noon.addingTimeInterval(-90_000)
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: UUID(), workoutType: "run", title: "Run", startedAt: start, durationSeconds: 2_700, appleHealthId: UUID().uuidString)], adding: ["user_id": me.uuidString])
        await rig.backend.seed("wearable_workouts", [Tables.WearableWorkoutRow(id: UUID(), sport: "running", startedAt: start.addingTimeInterval(120), endedAt: start.addingTimeInterval(2_760), energyKcal: 400)])
        let stores = rig.stores()
        await stores.history.load()
        #expect(stores.history.current.loads.count == 1)
    }

    @Test func `The strap's days are there without a connection`() async {
        let rig = Rig()
        await strap(rig.backend)
        let first = rig.stores()
        await first.recovery.load()
        let body = first.recovery.body
        #expect(body.value?.parts.count == 3)
        await rig.backend.fail(with: .offline)
        let next = rig.stores()
        await next.recovery.load()
        #expect(next.recovery.body == body)
    }

    @Test func `WHOOP's nights bring their times, and a night from the watch stays`() async {
        let rig = Rig(), today = chicago.startOfDay(for: noon), scene = await PreviewScene.dayOne.stores(now: noon, calendar: chicago, strap: true)
        defer { scene.close() }
        #expect(scene.recovery.strapDays.count == 30 && scene.recovery.strapDays.last?.day == today && scene.recovery.strapDays.last?.stages.count == 4)
        #expect(scene.recovery.nights.last.map { chicago.component(.hour, from: $0.asleep.end) } == 6 && scene.recovery.sleep.value?.bedtimeSpread != nil)

        await strap(rig.backend)
        let watch = Night(day: today, asleep: DateInterval(start: today.addingTimeInterval(-3_600), end: today.addingTimeInterval(21_600)), hours: 6.5)
        let stores = rig.stores(MemoryHealth(nights: [watch]))
        await stores.recovery.load()
        #expect(stores.recovery.nights.count == 30 && stores.recovery.nights.last == watch)
        // An older server knows no stages and no times, and nothing is made up for them.
        #expect(stores.recovery.strapDays.allSatisfy { $0.stages.isEmpty && $0.span == nil && $0.row.strain == nil })
    }

    @Test func `A workout finds WHOOP's record of it, and only that one`() async {
        let scene = await PreviewScene.dayOne.stores(now: noon, calendar: chicago, strap: true)
        defer { scene.close() }
        let row = scene.history.strapWorkouts[0]
        #expect(row.zones?.count == 6)
        #expect(scene.history.strapWorkout(from: row.startedAt.addingTimeInterval(300), seconds: 2_400)?.id == row.id)
        #expect(scene.history.strapWorkout(from: row.endedAt.addingTimeInterval(-300), seconds: 3_600) == nil && scene.history.strapWorkout(from: row.startedAt, seconds: 0) == nil)
    }

    @Test func `The app asks WHOOP again after a few hours, silently`() async {
        let rig = Rig()
        func connect(_ sync: Date) async {
            await rig.backend.clear("wearable_connections")
            await rig.backend.seed("wearable_connections", [Tables.ConnectionRow(provider: "whoop", status: "connected", connectedAt: noon.days(-9), lastSyncAt: sync, assistantsAt: noon)])
        }
        let store = rig.stores().wearable
        await connect(noon.addingTimeInterval(-3_600))
        #expect(await !store.keepCurrent())
        #expect(store.connection == .connected(lastSync: noon.addingTimeInterval(-3_600)) && store.uses == [.assistants])
        await connect(noon.addingTimeInterval(-5 * 3_600))
        // No answer changes nothing on the page.
        #expect(await !store.keepCurrent())
        #expect(store.connection == .connected(lastSync: noon.addingTimeInterval(-5 * 3_600)) && !store.isWorking)
        await rig.backend.answer("whoop-connect") { body in
            #expect(String(decoding: body, as: UTF8.self).contains(#""action":"sync""#))
            return Data("{}".utf8)
        }
        #expect(await store.keepCurrent())
        // The connection is gone, and every permission with it.
        await rig.backend.clear("wearable_connections")
        #expect(await !store.keepCurrent())
        #expect(store.connection == .notConnected && store.uses.isEmpty && store.body == nil)
    }

    @Test func `Connecting sends the person's consent`() async throws {
        let rig = Rig(), store = rig.stores().wearable
        await rig.backend.answer("whoop-connect") { body in
            let text = String(decoding: body, as: UTF8.self)
            if text.contains(#""action":"finish""#) { #expect(text.contains(#""consent":true"#)) }
            return Data(#"{"status":"connected"}"#.utf8)
        }
        await store.finishSignIn(try #require(URL(string: "atlas://whoop?code=abc&state=abcdefgh")))
        #expect(store.connection == .notConnected)
    }

    @Test func `A watch without a resting pulse uses the pulse during sleep`() async {
        let garmin = DataSource.other("com.garmin.connect.mobile"), nights = (0..<30).map { ago in
            let day = chicago.startOfDay(for: noon.addingTimeInterval(-Double(ago) * 86_400))
            return Night(day: day, asleep: DateInterval(start: day.addingTimeInterval(-3_600), end: day.addingTimeInterval(6 * 3_600)), hours: 7)
        }
        var health = MemoryHealth(readings: days(30, .sleepHours, 7, from: garmin), nights: nights, pulse: days(30, .restingHeartRate, 54, from: garmin), devices: ["com.garmin.connect.mobile": "Garmin Connect"])
        let stores = Rig().stores(health)
        await stores.recovery.load()
        #expect(stores.recovery.body.value?.parts.map(\.sign) == [.sleepingPulse])
        #expect(stores.recovery.vitals[.restingHeartRate]?.days.isEmpty == true)
        #expect(stores.recovery.name(of: garmin) == "Garmin Connect" && stores.recovery.name(of: .whoop) == nil)
        // A resting pulse is better, so the other one isn't even read.
        health.readings += days(30, .restingHeartRate, 50)
        let both = Rig().stores(health)
        await both.recovery.load()
        #expect(both.recovery.body.value?.parts.map(\.sign) == [.restingPulse] && both.recovery.sleepingPulse == nil)
    }

    @Test func `A typed night replaces the device's for that day only, and can be taken back`() async {
        let rig = Rig(), stores = rig.stores(MemoryHealth(readings: days(10, .sleepHours, 6)))
        await stores.recovery.load()
        func last() -> Double? { stores.recovery.vitals[.sleepHours]?.days.last?.value }
        #expect(last() == 6)
        stores.recovery.saveNight(bed: at(2026, 12, 13, 23), wake: at(2026, 12, 14, 7, 30), on: noon)
        #expect(last() == 8.5 && stores.recovery.nights.last?.hours == 8.5)
        #expect(stores.recovery.vitals[.sleepHours]?.days.count == 10 && stores.recovery.vitals[.sleepHours]?.primary == .appleWatch)
        stores.recovery.saveNight(hours: 40, on: noon)
        #expect(last() == 8.5)
        stores.recovery.saveNight(hours: 7, on: noon)
        await stores.sync.settle()
        #expect(last() == 7)
        #expect(await rig.backend.count("athlete_records") == 1)
        stores.recovery.removeNight(on: noon)
        #expect(last() == 6)
    }

    @Test func `Someone without a watch can still have nights`() async {
        let stores = Rig().stores()
        await stores.recovery.load()
        #expect(stores.recovery.body == .empty)
        stores.recovery.saveNight(hours: 7.5, on: noon)
        #expect(stores.recovery.vitals[.sleepHours]?.days.last?.value == 7.5 && stores.recovery.body == .empty)
        stores.recovery.removeNight(on: noon)
        #expect(stores.recovery.score == .empty)
    }
}
