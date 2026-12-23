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
        #expect(created.first?["category"] as? String == "compound" && created.first?["muscle_group"] as? String == "full_body")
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
}
