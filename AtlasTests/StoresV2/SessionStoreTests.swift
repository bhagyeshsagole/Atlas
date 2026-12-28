import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite struct SessionStoreTests {
    private func lift(_ backend: MemoryBackend, endedAgo hours: Double, minutes: Double = 60) async -> UUID {
        let id = UUID(), end = noon.addingTimeInterval(-hours * 3_600)
        await backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "lift", title: "Legs", startedAt: end.addingTimeInterval(-minutes * 60), endedAt: end, durationSeconds: Int(minutes * 60))], adding: ["user_id": me.uuidString])
        return id
    }

    private func recorded(_ source: DataSource, _ discipline: Discipline? = .lifting, startedAgo hours: Double, minutes: Double, kcal: Double? = nil, km: Double? = nil) -> RecordedSession {
        let start = noon.addingTimeInterval(-hours * 3_600)
        return RecordedSession(id: UUID(), type: discipline.map(History.workoutType) ?? "other", source: source, start: start, end: start.addingTimeInterval(minutes * 60), energyKcal: kcal, distanceKm: km, discipline: discipline)
    }

    // MARK: - After a workout

    @Test func `Each answer is saved at once, also without a connection`() async throws {
        let rig = Rig(), id = await lift(rig.backend, endedAgo: 1), stores = rig.stores()
        await stores.refresh()
        await rig.backend.fail(with: .offline)
        var session = try #require(stores.sessions.questions(after: id, title: "Legs"))
        #expect(session.effort == nil && session.feel == nil && session.sore == nil)
        session.effort = 8
        stores.sessions.save(session)
        // The app closes after the first answer.
        let next = rig.stores()
        await next.history.load()
        session = try #require(next.sessions.questions(after: id, title: "Legs"))
        #expect(session.effort == 8 && session.feel == nil)
        session.feel = .strong
        next.sessions.save(session)
        session.sore = [.quads]
        next.sessions.save(session)
        #expect(next.sessions.questions(after: id, title: "Legs") == nil, "Answered means done")

        await until { !next.journal.entries(on: noon).isEmpty }
        await rig.backend.fail(with: nil)
        next.sync.resume()
        await next.sync.settle()
        #expect(await rig.backend.value("workout_extras", "effort", where: id, key: "workout_id") == "8")
        #expect(await rig.backend.count("journal_entries") == 1)
        await next.history.load(force: true)
        #expect(next.history.current.loads.first?.total == 480)
        #expect(next.history.current.loads.first?.isHard == true)
    }

    @Test func `A sore place after a workout doesn't say that the journal was filled in`() async throws {
        let rig = Rig(), id = await lift(rig.backend, endedAgo: 1), stores = rig.stores()
        await stores.refresh()
        var session = try #require(stores.sessions.questions(after: id, title: "Legs"))
        session.sore = [.quads]
        stores.sessions.save(session)
        #expect(stores.journal.entries(on: noon).map(\.region) == [.quads])
        // Otherwise the day would count as one without alcohol, stress and late meals.
        #expect(stores.journal.journaled.isEmpty)
    }

    @Test func `What the person wrote in the journal stays`() async throws {
        let rig = Rig(), id = await lift(rig.backend, endedAgo: 1), stores = rig.stores()
        await stores.refresh()
        stores.journal.set(JournalEntry(day: noon, tag: .soreness, level: 4, region: .knee, note: "Since Friday"))
        var session = try #require(stores.sessions.questions(after: id, title: "Legs"))
        session.sore = [.quads]
        stores.sessions.save(session)
        #expect(stores.journal.entries(on: noon) == [JournalEntry(day: chicago.startOfDay(for: noon), tag: .soreness, level: 4, region: .knee, note: "Since Friday")])
        // Two workouts on one day keep their own answers.
        #expect(stores.records.list(.afterSession).map(\.sore) == [[.quads]])
    }

    @Test func `Nobody is asked twice or too late`() async throws {
        let rig = Rig(), closed = await lift(rig.backend, endedAgo: 1), old = await lift(rig.backend, endedAgo: 13), stores = rig.stores()
        await stores.refresh()
        #expect(stores.sessions.questions(after: old, title: "Legs") == nil)
        stores.sessions.close(try #require(stores.sessions.questions(after: closed, title: "Legs")))
        #expect(stores.sessions.questions(after: closed, title: "Legs") == nil)
        await stores.sync.settle()
        // Another phone of the same person knows it too.
        let phone = AthleteStores(account: me, backend: rig.backend, health: MemoryHealth(), directory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), defaults: UserDefaults(suiteName: UUID().uuidString)!, calendar: chicago, now: { noon })
        await phone.refresh()
        #expect(phone.sessions.questions(after: closed, title: "Legs") == nil)
    }

    // MARK: - Workouts that nobody logged

    @Test func `A workout from the watch is offered once and saved with its own times`() async throws {
        let rig = Rig(), watch = recorded(.appleWatch, startedAgo: 5, minutes: 52, kcal: 410)
        // WHOOP writes the same workout to Health, a little later and with other calories.
        let strap = recorded(.whoop, startedAgo: 4.95, minutes: 50, kcal: 520)
        let stores = rig.stores(MemoryHealth(recorded: [watch, strap]))
        #expect(stores.sessions.unlogged == nil)
        await stores.refresh()
        let offer = try #require(stores.sessions.unlogged)
        #expect(offer.source == .appleWatch && offer.minutes == 52 && offer.energyKcal == 410 && offer.healthID == watch.id)
        let set = FinishedSession.LoggedSet(set: StrengthSet(workout: UUID(), exercise: squat.id, date: offer.start, kg: 100, reps: 5))
        let id = try stores.sessions.add(offer, title: "Legs", sets: [set])
        #expect(try stores.sessions.add(offer, title: "Legs", sets: [set]) == id)
        await stores.sync.settle()
        await until { !stores.history.current.workouts.isEmpty }
        #expect(stores.sessions.unlogged == nil && stores.history.current.workouts.count == 1 && stores.history.current.workouts.first?.startedAt == watch.start)
        #expect(await rig.backend.count("workouts") == 1)
        #expect(await rig.backend.count("workout_sets") == 1)
        // The feed hides the entry of Health behind the Atlas workout by this ID.
        #expect(await rig.backend.value("workouts", "apple_health_id", where: id) == watch.id.uuidString.lowercased())
    }

    @Test func `A dismissed workout stays dismissed, also when a second device sends it later`() async throws {
        let rig = Rig(), strap = recorded(.whoop, startedAgo: 5, minutes: 40), stores = rig.stores(MemoryHealth(recorded: [strap]))
        await stores.refresh()
        stores.sessions.dismiss(try #require(stores.sessions.unlogged))
        #expect(stores.sessions.unlogged == nil)
        let next = rig.stores(MemoryHealth(recorded: [strap, recorded(.appleWatch, startedAgo: 5.02, minutes: 42)]))
        await next.refresh()
        #expect(next.sessions.unlogged == nil)
    }

    @Test func `Logged, short, old and unknown workouts are not offered`() async {
        let rig = Rig()
        _ = await lift(rig.backend, endedAgo: 4, minutes: 60)
        let stores = rig.stores(MemoryHealth(recorded: [
            // The watch called the climbing session strength training, and it was logged.
            recorded(.appleWatch, .bouldering, startedAgo: 5, minutes: 55),
            recorded(.appleWatch, .running, startedAgo: 9, minutes: 12),
            recorded(.appleWatch, .running, startedAgo: 60, minutes: 45),
            recorded(.appleWatch, nil, startedAgo: 12, minutes: 45),
        ]))
        await stores.refresh()
        #expect(stores.sessions.unlogged == nil)
    }

    @Test func `A run brings its distance`() async throws {
        let rig = Rig(), stores = rig.stores(MemoryHealth(recorded: [recorded(.other("com.garmin.connect.mobile"), .running, startedAgo: 3, minutes: 30, km: 6)]))
        await stores.refresh()
        try stores.sessions.add(try #require(stores.sessions.unlogged), title: "Run")
        await until { !stores.history.current.runs.isEmpty }
        #expect(stores.history.current.runs.first?.meters == 6_000)
    }
}
