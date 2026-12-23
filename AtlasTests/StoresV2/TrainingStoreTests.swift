import Foundation
import Testing
@testable import Atlas

@MainActor
struct TrainingStoreTests {
    @Test func planUsesTheLastSessions() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 6)
        let stores = rig.stores()
        await stores.history.load()
        let plan = stores.strength.plan(for: squat.id)
        #expect(plan.last.count == 3)
        #expect(plan.last.first?.kg == 112.5)
        // Eight reps are inside the range of six to ten, so the weight stays and the reps go up.
        #expect(plan.next?.action == .addReps)
        #expect(plan.next?.kg == 112.5)
        #expect(!plan.records.isEmpty)
        #expect(stores.history.load.value != nil)
    }

    @Test func aFriendsSharedSetsNeverCount() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 2)
        let id = UUID()
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "lift", startedAt: noon.addingTimeInterval(-3_600), durationSeconds: 600)], adding: ["user_id": friend.uuidString])
        await rig.backend.seed("workout_sets", [Tables.SetRow(id: UUID(), workoutId: id, exerciseId: squat.id, setNumber: 1, weightKg: 300, reps: 5, isWarmup: false, isEachHand: false,
                                                              workouts: .init(startedAt: noon.addingTimeInterval(-3_600)))], adding: ["user_id": friend.uuidString])
        let stores = rig.stores()
        await stores.history.load()
        #expect(stores.history.current.workouts.count == 2)
        #expect(stores.history.current.sets.map(\.kg).max() == 102.5)
    }

    @Test func aWorkoutCardHasTheNextWeightAndABoxForEachSet() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 4)
        let stores = rig.stores()
        await stores.history.load()
        stores.strength.unit = .kg
        stores.strength.setup("Rack 11", for: squat.id)
        let sheet = stores.strength.printSheet("Legs", exercises: [(squat.id, 3), (UUID(), 4)])
        #expect(sheet.sections.first?.rows.count == 1)
        let shown = sheet.sections.first?.rows.first; #expect(shown == .init(text: "Back Squat", detail: "107.5 kg, 9 to 10 reps, Rack 11", boxes: 3))
        // A new exercise has no target, and none is made up.
        #expect(rig.stores().strength.printSheet("Empty", exercises: [(squat.id, 3)]).isEmpty)
    }

    @Test func aRunShowsWhatHealthKnows() async throws {
        let rig = Rig(), id = UUID(), start = noon.addingTimeInterval(-7_200)
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "run", startedAt: start, durationSeconds: 1_800, appleHealthId: "h")], adding: ["user_id": me.uuidString])
        await rig.backend.seed("run_details", [Tables.RunRow(id: UUID(), workoutId: id, distanceKm: 6, workouts: .init(startedAt: start, durationSeconds: 1_800, appleHealthId: "h"))], adding: ["user_id": me.uuidString])
        var health = MemoryHealth()
        health.steps = 5_100
        health.samples = (0...360).map { step -> EffortTrace.Sample in
            let seconds = Double(step) * 5
            return (seconds, seconds * 3.3, step < 180 ? 140 : 171)
        }
        let stores = rig.stores(health)
        await stores.history.load()
        stores.endurance.maximumHeartRate = 190
        await stores.endurance.loadDetail(id)
        #expect(stores.endurance.form[id]??.cadence == 170)
        #expect(stores.endurance.zoneTime[id]?.values.reduce(0, +) == 1_800)
        // Half an hour is too short for drift.
        #expect(stores.endurance.drift[id] == .some(nil))
        // Without steps there is no cadence, and it isn't zero.
        let bare = rig.stores()
        await bare.history.load()
        await bare.endurance.loadDetail(id)
        #expect(bare.endurance.form[id] == .some(nil) && bare.endurance.zoneTime[id] == [:])
    }

    /// Three years ago the athlete squatted more than ever since and sent V5. Neither may count as new today.
    @Test func recordsCompareWithTheWholeLog() async throws {
        let rig = Rig(), old = noon.addingTimeInterval(-3 * 365 * 86_400), first = UUID(), climb = UUID()
        func seed(_ id: UUID, _ type: String, _ date: Date) async {
            await rig.backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: type, startedAt: date, durationSeconds: 3_600, updatedAt: date.addingTimeInterval(0.123_456))], adding: ["user_id": me.uuidString])
        }
        func send(_ workout: UUID, _ date: Date) async {
            await rig.backend.seed("climbing_logs", [Tables.ClimbRow(id: UUID(), workoutId: workout, gradeSystem: "v_scale", grade: "V5", attempts: 1, result: "send", loggedAt: date)], adding: ["user_id": me.uuidString])
        }
        await seedSquats(rig.backend, weeks: 6)
        await seed(first, "lift", old)
        await rig.backend.seed("workout_sets", [Tables.SetRow(id: UUID(), workoutId: first, exerciseId: squat.id, setNumber: 1, weightKg: 180, reps: 8, isWarmup: false, isEachHand: false, workouts: .init(startedAt: old))], adding: ["user_id": me.uuidString])
        await seed(climb, "climb", old); await send(climb, old)
        let today = UUID(), now = noon.addingTimeInterval(-3_600)
        await seed(today, "climb", now); await send(today, now)

        let stores = rig.stores()
        await stores.history.load()
        let log = stores.history.current
        #expect(log.workouts.count == 9 && log.workouts.contains { $0.id == first })
        #expect(log.log.records[squat.id]?.contains { $0.kind == .weight } != true)
        #expect(log.log.points[squat.id]?.map(\.topKg).max() == 180)
        let moments = stores.highlights.moments(for: today)
        #expect(!(moments.rest + [moments.hero].compactMap(\.self)).contains { $0.kind == .firstSend(grade: "V5") })
        stores.highlights.set(.badges, on: true)
        #expect(stores.highlights.badges.first { $0.kind == .firstSession }?.earnedOn == old)

        // The next day the old sets come from the phone, also after a restart. A set that vanishes on the server without a change to its workout shows that.
        let heavy = try #require(log.sets.first { $0.workout == first }?.id)
        await rig.backend.forget("workout_sets", heavy)
        let reopened = rig.stores()
        rig.clock.move(3_600)
        await reopened.history.load()
        #expect(reopened.history.current.sets.contains { $0.id == heavy } && reopened.history.current.workouts.count == 9)
        // Once a week, or when the athlete asks for it, everything is read again.
        await reopened.history.load(everything: true)
        #expect(!reopened.history.current.sets.contains { $0.id == heavy } && reopened.history.current.workouts.count == 9)
    }

    @Test func theSameWorkoutsAgreeAfterTheCacheRoundedTheirTimes() throws {
        let id = UUID(), changed = noon.addingTimeInterval(0.123_956)
        func rows(_ date: Date?, _ ids: UUID...) -> History.Rows { .init(workouts: ids.map { .init(id: $0, workoutType: "lift", startedAt: noon, updatedAt: date) }) }
        let later = noon.addingTimeInterval(60), server = rows(changed, id)
        let saved = try RowCoder.read(History.Rows.self, RowCoder.encoder.encode(server))
        #expect(saved.workouts != server.workouts && saved.agrees(with: server, before: later))
        #expect(!saved.agrees(with: rows(changed.addingTimeInterval(1), id), before: later))
        #expect(!saved.agrees(with: rows(changed, UUID()), before: later) && !saved.agrees(with: rows(changed, id, UUID()), before: later) && !saved.agrees(with: rows(nil, id), before: later))
        // A newer workout doesn't matter here. It is read each time.
        #expect(saved.agrees(with: History.Rows(), before: noon))
    }

    /// An old workout that is edited, moved or deleted elsewhere has to change the records at the next refresh.
    @Test func anOldWorkoutThatChangesIsReadAgain() async throws {
        let rig = Rig(), old = noon.addingTimeInterval(-400 * 86_400), first = UUID(), other = UUID(), mine = ["user_id": me.uuidString]
        func workout(_ id: UUID, _ date: Date, changed: Date) -> Tables.WorkoutRow { .init(id: id, workoutType: "lift", startedAt: date, durationSeconds: 3_600, updatedAt: changed) }
        func set(_ workout: UUID, _ date: Date, _ kg: Double) -> Tables.SetRow { .init(id: UUID(), workoutId: workout, exerciseId: squat.id, setNumber: 1, weightKg: kg, reps: 5, isWarmup: false, isEachHand: false, workouts: .init(startedAt: date)) }
        // The server's times are finer than the ones the phone keeps.
        let changed = old.addingTimeInterval(0.123_456)
        await rig.backend.seed("exercises", [squat])
        await rig.backend.seed("workouts", [workout(first, old, changed: changed), workout(other, old, changed: changed)], adding: mine)
        await rig.backend.seed("workout_sets", [set(first, old, 100), set(other, old, 140)], adding: mine)
        func heaviest(_ stores: AthleteStores) -> Double? { stores.history.current.sets.map(\.kg).max() }
        let stores = rig.stores()
        await stores.history.load()
        #expect(heaviest(stores) == 140)

        await rig.backend.forget("workouts", other)
        await rig.backend.forget("workout_sets", try #require(stores.history.current.sets.first { $0.workout == other }?.id))
        rig.clock.move(600)
        await stores.history.load()
        #expect(heaviest(stores) == 100 && stores.history.current.workouts.map(\.id) == [first])

        // A corrected weight, and the workout says that it changed.
        await rig.backend.forget("workout_sets", try #require(stores.history.current.sets.first?.id))
        await rig.backend.seed("workout_sets", [set(first, old, 90)], adding: mine)
        await rig.backend.forget("workouts", first)
        await rig.backend.seed("workouts", [workout(first, old, changed: noon)], adding: mine)
        rig.clock.move(600)
        await stores.history.load()
        #expect(heaviest(stores) == 90)

        // Moved to last week, it is there once.
        let recent = noon.addingTimeInterval(-7 * 86_400)
        await rig.backend.forget("workout_sets", try #require(stores.history.current.sets.first?.id))
        await rig.backend.seed("workout_sets", [set(first, recent, 90)], adding: mine)
        await rig.backend.forget("workouts", first)
        await rig.backend.seed("workouts", [workout(first, recent, changed: noon.addingTimeInterval(60))], adding: mine)
        rig.clock.move(600)
        await stores.history.load()
        #expect(stores.history.current.workouts.count == 1 && stores.history.current.sets.count == 1)
        #expect(stores.history.current.workouts.first?.startedAt == recent)
    }

    @Test func aSessionInABasementGymIsThereAtOnceAndArrivesOnce() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 5)
        let stores = rig.stores()
        await stores.history.load()
        await rig.backend.fail(with: .offline)

        let id = UUID()
        let sets = (0..<3).map { _ in FinishedSession.LoggedSet(set: StrengthSet(workout: id, exercise: squat.id, date: noon, kg: 120, reps: 5, rir: 1, kind: .normal)) }
        try stores.history.save(FinishedSession(id: id, discipline: .lifting, title: "Legs", start: noon, end: noon.addingTimeInterval(3_000), seconds: 3_000, sets: sets,
                                                extras: Tables.ExtrasRow(workoutId: id, effort: 9, editedAt: noon)))
        await stores.sync.settle()
        for _ in 0..<600 where !stores.history.current.workouts.contains(where: { $0.id == id }) { try await Task.sleep(for: .milliseconds(5)) }
        #expect(stores.strength.plan(for: squat.id).last.first?.kg == 120)
        #expect(stores.sync.waiting == 3)
        #expect(await rig.backend.count("workouts") == 5)

        // After a restart without a connection it is still there.
        let reopened = rig.stores()
        await reopened.history.load()
        #expect(reopened.history.state.value?.workouts.count == 6)
        if case .offline = reopened.history.state {} else { Issue.record("Expected the last known training") }

        await rig.backend.fail(with: nil)
        reopened.sync.resume()
        await reopened.sync.settle()
        reopened.sync.resume()
        await reopened.sync.settle()
        #expect(await rig.backend.count("workouts") == 6)
        #expect(await rig.backend.count("workout_sets") == 18)
        #expect(await rig.backend.count("workout_extras") == 1)
        // The workout goes first, because its sets belong to it.
        #expect(await rig.backend.writes.map(\.table) == ["workouts", "workout_sets", "workout_extras"])
    }

    @Test func setsWaitForTheirWorkout() async throws {
        let rig = Rig(), stores = rig.stores()
        await rig.backend.hide(["workouts"])
        let id = UUID()
        try stores.history.save(FinishedSession(id: id, discipline: .lifting, title: "Legs", start: noon, end: noon, seconds: 60,
                                                sets: [.init(set: StrengthSet(workout: id, exercise: squat.id, date: noon, kg: 100, reps: 5))]))
        await stores.sync.settle()
        #expect(await rig.backend.count("workout_sets") == 0)
        #expect(stores.sync.waiting == 2)
    }

    @Test func platesAndSwapsFollowTheGym() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 1)
        let press = Tables.ExerciseRow(id: UUID(), name: "Leg Press", muscleGroup: "quads", category: "machine")
        let goblet = Tables.ExerciseRow(id: UUID(), name: "Goblet Squat Dumbbell", muscleGroup: "quads", category: "compound")
        await rig.backend.seed("exercises", [press, goblet])
        let stores = rig.stores()
        await stores.history.load()
        #expect(stores.strength.plates(for: Units.kg(pounds: 225))?.plates == [45, 45])
        var hotel = GymProfile.preset(.travel, name: "Hotel", unit: .lb)
        hotel.equipment = [.dumbbell, .bodyweight]
        stores.strength.save(hotel)
        stores.strength.gymID = hotel.id
        #expect(stores.strength.swaps(for: squat.id).map(\.name) == ["Goblet Squat Dumbbell"])
        stores.strength.setup("Seat 4", for: press.id)
        #expect(stores.strength.plan(for: press.id).setup == "Seat 4")
    }

    @Test func theTotalIsMissingWithoutAllThreeLifts() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 2)
        let stores = rig.stores()
        await stores.history.load()
        #expect(stores.strength.total.squat != nil)
        #expect(stores.strength.total.kg == nil)
        #expect(stores.strength.dots(female: false) == nil)
    }

    @Test func momentsShowOnceAndTheBiggestLeads() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 3)
        let stores = rig.stores()
        await stores.history.load()
        let last = try #require(stores.history.current.workouts.last)
        let moments = stores.highlights.moments(for: last.id)
        let hero = try #require(moments.hero)
        #expect(hero.size == .medium)
        stores.highlights.markSeen([hero] + moments.rest)
        #expect(stores.highlights.moments(for: last.id).hero == nil)
        #expect(stores.highlights.moments(for: last.id).rest.isEmpty)
    }

    @Test func aStudioPictureHasNoEmptyNumbers() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 3)
        let stores = rig.stores()
        await stores.history.load()
        let last = try #require(stores.history.current.workouts.last)
        let values = stores.studio.values(for: last.id)
        #expect(values[.volume] == 2_520.0)
        #expect(values[.distance] == nil)
        #expect(values[.sleep] == nil)
        #expect(stores.studio.templates(for: last.id).allSatisfy { $0.kind != .running })
    }

    @Test func aStrapSessionCountsOnce() {
        let id = UUID(), start = noon
        var rows = History.Rows()
        rows.workouts = [.init(id: id, workoutType: "run", startedAt: start, durationSeconds: 3_000)]
        rows.wearable = [
            .init(id: UUID(), sport: "running", startedAt: start.addingTimeInterval(60), endedAt: start.addingTimeInterval(2_900)),
            .init(id: UUID(), sport: "Weightlifting", startedAt: start.addingTimeInterval(20_000), endedAt: start.addingTimeInterval(23_600)),
            .init(id: UUID(), sport: "yoga", startedAt: start.addingTimeInterval(40_000), endedAt: start.addingTimeInterval(43_600)),
        ]
        let loads = History(rows).loads
        #expect(loads.map(\.discipline) == [.running, .lifting])
        #expect(loads.first?.id == id)
    }

    @Test func colorGradesStayOutOfThePyramid() {
        var rows = History.Rows()
        rows.workouts = [.init(id: friend, workoutType: "climb", startedAt: noon, durationSeconds: 3_600)]
        rows.climbs = [
            .init(id: UUID(), workoutId: friend, gradeSystem: "color", grade: "Blue", attempts: 1, result: "send", loggedAt: noon),
            .init(id: UUID(), workoutId: friend, gradeSystem: "v_scale", grade: "V4 · Red", attempts: 1, result: "flash", loggedAt: noon),
            .init(id: UUID(), workoutId: friend, gradeSystem: "v_scale", grade: "V5", attempts: 3, result: "project", loggedAt: noon),
        ]
        let history = History(rows)
        #expect(history.climbs.map(\.grade) == ["V4", "V5"])
        #expect(history.climbs.map(\.outcome) == [.flash, .attempt])
        #expect(history.climbs.allSatisfy { $0.mode == nil && $0.place == nil })
    }
}

@MainActor
struct RecoveryStoreTests {
    private func days(_ count: Int, _ vital: Vital, _ source: DataSource = .appleWatch, _ value: (Int) -> Double) -> [Reading] {
        (0..<count).map { Reading(vital: vital, source: source, day: chicago.startOfDay(for: noon.addingTimeInterval(-Double($0) * 86_400)), value: value($0)) }
    }

    @Test func nothingMeasuredIsNotAZero() async {
        let rig = Rig(), stores = rig.stores(MemoryHealth(wasAsked: false))
        await stores.recovery.load()
        #expect(stores.recovery.score == .permissionDenied(.health))
        #expect(rig.stores().recovery.score == .loading)
        let asked = rig.stores()
        await asked.recovery.load()
        #expect(asked.recovery.score == .empty)
        #expect(asked.recovery.sleep == .empty)
    }

    @Test func whoopAndAppleHeartRateVariabilityStayApart() async {
        let rig = Rig()
        await rig.backend.seed("wearable_days", (0..<30).map {
            Tables.WearableDayRow(provider: "whoop", day: DayStamp(noon.addingTimeInterval(-Double($0) * 86_400), calendar: chicago), hrvRmssdMs: 70, restingHeartRate: 50, recoveryScore: 80, isCalibrating: false)
        })
        let stores = rig.stores(MemoryHealth(readings: days(30, .hrvSDNN) { 45 + Double($0 % 3) } + days(30, .restingHeartRate) { 52 + Double($0 % 2) }))
        await stores.recovery.load()
        #expect(stores.recovery.vitals[.hrvSDNN]?.primary == .appleWatch)
        #expect(stores.recovery.vitals[.hrvRMSSD]?.primary == .whoop)
        #expect(stores.recovery.sources(of: .restingHeartRate).count == 2)
        #expect(stores.recovery.score.value != nil)
        #expect(stores.recovery.whoopScores.count == 30)
        stores.recovery.choose(.appleWatch, for: .restingHeartRate)
        #expect(stores.recovery.vitals[.restingHeartRate]?.primary == .appleWatch)
    }

    @Test func journalPatternsNeedAnsweredDays() async throws {
        let rig = Rig(), readings = days(30, .hrvSDNN) { $0 % 3 == 1 ? 38 : 52 + Double($0 % 2) }
        let stores = rig.stores(MemoryHealth(readings: readings))
        await stores.recovery.load()
        for offset in 0..<30 {
            let day = noon.addingTimeInterval(-Double(offset) * 86_400)
            // The evening before a low morning.
            if offset % 3 == 2 { stores.journal.set(JournalEntry(day: day, tag: .alcohol)) } else { stores.journal.finish(day) }
        }
        await stores.sync.settle()
        let vital = try #require(stores.recovery.vitals[.hrvSDNN])
        let pattern = try #require(stores.journal.patterns(for: vital).first)
        #expect(pattern.tag == .alcohol)
        #expect(pattern.difference < 0)
        try await stores.journal.remove(.alcohol, on: noon.addingTimeInterval(-2 * 86_400))
        await stores.journal.load()
        #expect(stores.journal.entries(on: noon.addingTimeInterval(-2 * 86_400)).isEmpty)
        // The day still counts as answered.
        #expect(stores.journal.journaled.count == 30)
    }

    @Test func aVacationPausesTheStreak() async {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 4)
        let stores = rig.stores()
        await stores.history.load()
        let before = stores.recovery.streak
        stores.recovery.start(.vacation, on: noon)
        #expect(stores.recovery.activeModes.count == 1)
        #expect(stores.recovery.streak >= before)
        stores.recovery.end(stores.recovery.activeModes[0])
        #expect(stores.recovery.modes[0].end != nil)
    }

    @Test func cragConditionsAreTypedUntilThereIsAProvider() async {
        let rig = Rig(), stores = rig.stores()
        #expect(await stores.climbing.conditions(at: "Devil's Lake") == .failure(.needsSetup("Weather provider")))
        stores.climbing.save(CragConditions(date: noon.addingTimeInterval(-86_400), place: "Devil's Lake", friction: .good))
        stores.climbing.save(CragConditions(date: noon, place: "Devil's Lake", celsius: 8, humidity: 40, friction: .great))
        #expect(stores.climbing.cragNotes.map(\.friction) == [.great, .good])
        #expect(stores.climbing.cragNotes.first?.isManual == true)
    }

    @Test func aReadingIsShownAndOnlyTheAthletesPartIsKept() async throws {
        struct Sunny: CragWeatherSource {
            func conditions(at place: String, on date: Date) async throws -> CragConditions {
                CragConditions(date: date, place: place, celsius: 8, humidity: 40, windKph: 5, rainedWithinADay: false, isManual: false, found: "Devil's Lake State Park")
            }
        }
        let rig = Rig()
        let climbing = AthleteStores(account: me, backend: rig.backend, health: MemoryHealth(), weather: Sunny(), directory: rig.directory, defaults: rig.defaults, now: { noon }).climbing
        var reading = try await climbing.conditions(at: "Devil's Lake").get()
        #expect(reading.celsius == 8 && !reading.isManual)
        reading.friction = .great
        climbing.save(reading)
        #expect(climbing.cragNotes == [CragConditions(date: noon, place: "Devil's Lake", friction: .great)])
    }
}
