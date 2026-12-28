import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-101…F-143 session start, holds and finish", .serialized)
struct SessionStepsTests {
    private let account = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    // MARK: Holds

    @Test("A hold runs on dates, pauses and goes back to the start")
    func hold() {
        var hold = HoldTimer(seconds: 30)
        #expect(hold.remaining(at: start) == 30 && !hold.isRunning(at: start))
        hold.toggle(now: start)
        #expect(hold.remaining(at: at(9.5)) == 21 && hold.endsAt(now: at(9.5)) == at(30))
        hold.toggle(now: at(10))
        #expect(hold.remaining(at: at(500)) == 20 && hold.recorded(at: at(500)) == 10)
        hold.toggle(now: at(500))
        #expect(hold.isDone(at: at(520)) && !hold.isRunning(at: at(520)) && hold.progress(at: at(900)) == 1)
        #expect(hold.recorded(at: at(900)) == 30, "Time after the end isn't held")
        hold.toggle(now: at(900))
        #expect(hold == HoldTimer(seconds: 30))
    }

    @Test("A longer hold keeps what was held, and a clock that goes back adds nothing")
    func adjust() {
        var hold = HoldTimer(seconds: 30)
        hold.toggle(now: start)
        hold.adjust(by: 15, now: at(10))
        #expect(hold.remaining(at: at(10)) == 35)
        #expect(hold.remaining(at: at(-60)) == 45)
        hold.adjust(by: 1_000, now: at(10))
        #expect(hold.seconds == 300)
        #expect(HoldTimer(seconds: 0).seconds == 5)
        var done = HoldTimer(seconds: 20)
        done.toggle(now: start)
        done.adjust(by: 10, now: at(20))
        #expect(done.isDone(at: at(20)) && done.recorded(at: at(20)) == 30)
    }

    @Test("Holds return with the session")
    func snapshot() throws {
        let logger = WorkoutLoggerService(name: "Stretch", workoutType: "stretch")
        let set = LoggedSet(id: UUID(), weightText: "", repsText: "45", isWarmup: false, isEachHand: false)
        logger.exercises = [LoggedExercise(exercise: exercise("Pigeon"), prefillSets: [set])]
        logger.toggleHold(for: set, now: start)
        let saved = try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(logger.snapshot))
        let next = WorkoutLoggerService(name: "Stretch", workoutType: "stretch")
        next.restore(saved)
        let restored = try #require(next.exercises.first?.sets.first)
        #expect(next.hold(for: restored).remaining(at: at(15)) == 30)
        next.recordHolds(now: at(15))
        next.recordHolds(now: at(40))
        #expect(next.exercises.first?.sets.first?.repsText == "15", "A second try must not add the time in between")
    }

    // MARK: Start

    private func exercise(_ name: String) -> Exercise {
        Exercise(id: UUID(), name: name, muscle_group: "core", category: "bodyweight", is_default: true, created_by: nil)
    }

    private func described(_ name: String, holds: [Int?]) -> ParsedExercise {
        ParsedExercise(name: name, muscleGroup: "flexibility", sets: holds.enumerated().map {
            ParsedSet(setNumber: $0.offset + 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: true, holdDurationSeconds: $0.element)
        })
    }

    @Test("A described stretch that isn't in the library is created with values the database accepts")
    func stretch() async throws {
        let server = StubServer(), known = exercise("Pigeon")
        defer { server.close() }
        server.signIn(account)
        let library = String(decoding: try JSONEncoder().encode([known]), as: UTF8.self)
        server.on("/rest/v1/exercises") { $0.method == "GET" ? .json(200, library) : .json(201, "") }
        server.on("/rest/v1/workout_sets") { _ in .json(200, "[]") }
        let logger = WorkoutLoggerService(name: "Stretch", workoutType: "stretch", supabase: server.client())
        try await logger.add([described(" pigeon ", holds: [45, nil]), described("Couch stretch", holds: [60]), described("Pigeon", holds: [10])], for: account)
        #expect(logger.exercises.map(\.exercise.name) == ["Pigeon", "Couch stretch"])
        #expect(logger.exercises.map { $0.sets.map(\.repsText) } == [["45", "30"], ["60"]])
        let created = server.calls(to: "/rest/v1/exercises").filter { $0.method == "POST" }.flatMap(\.rows)
        #expect(created.map { $0["name"] as? String } == ["Couch stretch"])
        let entry = try #require(ExerciseCatalog["Couch stretch"])
        #expect(created.first?["category"] as? String == entry.category && created.first?["muscle_group"] as? String == entry.muscle)
    }

    @Test("A lift starts with every exercise and no finished set, and a failed read adds nothing")
    func lift() async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        server.on("/rest/v1/exercises") { _ in .json(500, "{}") }
        let logger = WorkoutLoggerService(name: "Custom", workoutType: "lift", supabase: server.client())
        await #expect(throws: (any Error).self) { try await logger.add([described("Zercher squat", holds: [nil])], for: account) }
        #expect(logger.exercises.isEmpty)
        server.on("/rest/v1/exercises") { $0.method == "GET" ? .json(200, "[]") : .json(201, "") }
        server.on("/rest/v1/workout_sets") { _ in .json(200, "[]") }
        try await logger.add([described("Zercher squat", holds: [nil])], for: account)
        #expect(logger.exercises.map(\.exercise.name) == ["Zercher squat"] && logger.exercises[0].sets.isEmpty)
    }

    // MARK: Finish

    @Test("A failed save counts nothing, and a finished workout counts once")
    func finish() async throws {
        let server = StubServer(), name = "atlas.test.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer {
            server.close()
            defaults.removePersistentDomain(forName: name)
        }
        server.signIn(account)
        for table in ["workout_sets", "ai_insights", "exercises"] { server.on("/rest/v1/" + table) { $0.method == "GET" ? .json(200, "[]") : .json(201, "") } }
        server.on("/rest/v1/workouts") { $0.method == "GET" ? .json(200, "[]") : .json(500, "{}") }
        let milestones = MilestoneTracker(defaults: defaults), reviews = ReviewPromptManager(defaults: defaults)
        let logger = WorkoutLoggerService(name: "Stretch", workoutType: "stretch", supabase: server.client())
        logger.exercises = [LoggedExercise(exercise: exercise("Pigeon"), prefillSets: [LoggedSet.empty()])]
        var donated: [UUID] = []
        func finish() async throws -> WorkoutLoggerService.Finished {
            try await logger.finish(for: account, milestones: milestones, reviews: reviews) { donated.append($0) }
        }
        await #expect(throws: (any Error).self) { try await finish() }
        #expect(milestones.workoutCount == 0 && donated.isEmpty)
        server.on("/rest/v1/workouts") { $0.method == "GET" ? .json(200, "[]") : .json(201, "") }
        let first = try await finish(), second = try await finish()
        #expect(first == second && milestones.workoutCount == 1 && first.milestone != nil && first.records == 0)
        for _ in 0..<200 where donated.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(donated == [first.id])
        #expect(defaults.integer(forKey: "review.positiveMoments") == 1)
        let reps = server.calls(to: "/rest/v1/workout_sets").filter { $0.method == "POST" }.flatMap(\.rows).compactMap { $0["reps"] as? Int }
        #expect(reps == [30], "A stretch without the timer keeps its planned length")
    }

    @Test("A timed run keeps its distance and pace on this device, and counts once")
    func run() async throws {
        let rig = Rig(), stores = rig.stores(), name = "atlas.test.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        await stores.history.load()
        let logger = WorkoutLoggerService(name: "Run", workoutType: "run")
        #expect(logger.isPlainRun)
        logger.startTimer(at: noon.addingTimeInterval(-1_560))
        let milestones = MilestoneTracker(defaults: defaults), reviews = ReviewPromptManager(defaults: defaults)
        let first = try logger.finishRun(at: noon, meters: 5_000, in: stores, milestones: milestones, reviews: reviews)
        let second = try logger.finishRun(at: noon.addingTimeInterval(60), meters: 9_000, in: stores, milestones: milestones, reviews: reviews)
        #expect(first == second && milestones.workoutCount == 1 && logger.isSaved && logger.elapsedSeconds == 1_560)
        await until { stores.history.current.workouts.contains { $0.id == first.id } }
        let fact = try #require(stores.history.current.facts.first { $0.id == first.id })
        #expect(fact.discipline == .running && fact.minutes == 26 && fact.meters == 5_000)
        logger.exercises = [LoggedExercise(exercise: exercise("Drill"), prefillSets: [])]
        #expect(!logger.isPlainRun, "A run with exercises keeps the page for sets")
    }

    @Test("A mistyped distance is caught, and world records pass")
    func tooFast() {
        #expect(Discipline.running.isTooFast(52_000, in: 1_560) && !Discipline.running.isTooFast(5_200, in: 1_560))
        #expect(!Discipline.running.isTooFast(100, in: 10) && Discipline.running.isTooFast(5_000, in: 0))
        #expect(!Discipline.swimming.isTooFast(50, in: 20) && Discipline.swimming.isTooFast(1_000, in: 300))
        #expect(!Discipline.cycling.isTooFast(56_800, in: 3_600) && !Discipline.lifting.isTooFast(1_000, in: 1))
    }

    @Test("Without a connection, a saved run waits and still has its line in the history")
    func unsent() async throws {
        let rig = Rig(), stores = rig.stores(), run = UUID()
        await stores.history.load()
        await rig.backend.fail(with: .offline)
        var session = FinishedSession(id: run, discipline: .running, title: "Run", start: noon.addingTimeInterval(-1_800), end: noon, seconds: 1_800)
        session.meters = 6_000
        try stores.history.save(session)
        await stores.sync.settle()
        #expect(await stores.sync.waitingIDs(Tables.workouts.name) == ["\(run)"], "The list looks for the session under this name")
        let rows = stores.history.current, row = try #require(rows.workouts.first { $0.id == run }), item = WorkoutFeedItem(row, in: rows)
        #expect(item.title == "Run" && item.runStats?.distanceKm == 6 && item.runStats?.avgPaceSecPerKm == 300 && item.liftStats == nil && !item.isMerged)
    }

    @Test("Deleting a session that was never sent works without a connection, and nothing of it arrives later")
    func deletedBeforeItWasSent() async throws {
        let rig = Rig(), stores = rig.stores(), gone = UUID(), kept = UUID()
        await stores.history.load()
        await rig.backend.fail(with: .offline)
        for (id, meters) in [(gone, 6_000.0), (kept, 4_000)] {
            var session = FinishedSession(id: id, discipline: .running, title: "Run", start: noon.addingTimeInterval(-1_800), end: noon, seconds: 1_800)
            session.meters = meters
            session.extras = stores.history.extras(id)
            try stores.history.save(session)
        }
        await stores.sync.settle()
        try await stores.history.delete(gone) { throw Problem.offline }
        #expect(stores.history.current.workouts.map(\.id) == [kept])
        #expect(await stores.sync.waitingIDs(Tables.workouts.name) == ["\(kept)"] && stores.sync.waiting == 3, "The workout, its distance and its extras stay for the other run")
        await rig.backend.fail(with: nil)
        stores.sync.resume()
        await stores.sync.settle()
        #expect(stores.sync.waiting == 0 && stores.sync.refused.isEmpty)
        #expect(await rig.backend.count("workouts") == 1)
        #expect(await rig.backend.count("run_details") == 1)
        // The server has this one, so without an answer it has to stay.
        await #expect(throws: Problem.offline) { try await stores.history.delete(kept) { throw Problem.offline } }
        #expect(stores.history.current.workouts.map(\.id) == [kept])
    }
}
