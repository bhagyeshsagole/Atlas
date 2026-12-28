import Foundation
import Testing
@testable import Atlas

/// Planned sessions in the chat, spoken sets, and the way into a running session.
@MainActor @Suite struct RoutineChatTests {
    private final class Reader {
        var replies: [String] = []
        private(set) var read: [LogRequest] = []
        func take(_ request: LogRequest) throws -> String {
            read.append(request)
            guard !replies.isEmpty else { throw AskStore.Failure.offline }
            return replies.removeFirst()
        }
    }

    private let push = #"{"title": "Push day", "exercises": [{"name": "Bench Press", "muscle": "chest", "sets": 4, "reps": 6, "rest": 150}, {"name": "Box Jump", "muscle": "quads", "sets": 3, "reps": 3}]}"#

    private func start(asking: Bool = true) async -> (AthleteStores, Reader) {
        let stores = Rig().stores(), reader = Reader()
        await stores.refresh()
        stores.ask.read = { try reader.take($0) }
        if asking { stores.ask.allow(asking: true) }
        return (stores, reader)
    }

    private func say(_ stores: AthleteStores, _ text: String, routine: Bool = false) async -> AskAnswer? {
        stores.ask.say(AskMessage(text: text, isRoutine: routine))
        await stores.ask.settle()
        guard case .answered(let answer) = stores.ask.state else { return nil }
        return answer
    }

    @Test func `A wish for a session gives one that can be changed in words and by hand`() async throws {
        let (stores, reader) = await start()
        reader.replies = [push, #"{"title": "Short push", "exercises": [{"name": "Bench Press", "muscle": "chest", "sets": 2, "reps": 6}]}"#]
        let first = try #require(await say(stores, "Build me a push day"))
        #expect(first.routine?.items.count == 2 && first.entries.isEmpty && !stores.ask.isPlanning)
        #expect(reader.read[0].model == ClaudeModel.coach && reader.read[0].system == RoutineReading.instructions && reader.read[0].photo == nil)
        var plan = try #require(first.routine)
        plan.items[0].target.sets = 5
        stores.ask.change(plan, in: first.id)
        let second = try #require(await say(stores, "Make it shorter"))
        #expect(reader.read[1].text.contains("Bench Press 5 x 6") && second.routine?.title == "Short push")
        #expect(stores.ask.turns.count == 2 && stores.ask.turns[0].routine == plan)
        // A saved one is finished. The next wish starts from nothing.
        stores.ask.markSaved(UUID(), in: second.id)
        reader.replies = [push]
        _ = await say(stores, "legs", routine: true)
        #expect(reader.read[2].text.contains("legs") && !reader.read[2].text.contains("so far"))
    }

    @Test func `Nothing is sent before the person agrees, and a reply without a session says so`() async throws {
        let (stores, reader) = await start(asking: false)
        #expect(await say(stores, "Build me a push day") == nil)
        #expect(stores.ask.state == .needsConsent && reader.read.isEmpty)
        stores.ask.allow(asking: true)
        reader.replies = ["I can't."]
        stores.ask.sayAgain()
        await stores.ask.settle()
        guard case .answered(let answer) = stores.ask.state else { Issue.record("\(stores.ask.state)"); return }
        #expect(answer.routine == nil && answer.missing == [.noRoutine])
        #expect(await say(stores, "Build me a leg day") == nil)
        #expect(stores.ask.state == .failed(.offline) && !stores.ask.isPlanning)
    }

    @Test func `A session in an answer survives being written to disk, and older answers still open`() throws {
        var answer = AskAnswer(question: "Push", pieces: [], facts: [])
        let old = try JSONEncoder().encode(answer)
        #expect(try JSONDecoder().decode(AskAnswer.self, from: old).routine == nil)
        answer.routine = RoutineReading.plan(in: push)
        #expect(try JSONDecoder().decode(AskAnswer.self, from: JSONEncoder().encode(answer)) == answer)
        #expect(!AskNext.after(answer).isEmpty)
    }

    @Test func `Spoken sets are read on the phone, and a name alone adds the exercise`() async throws {
        let (stores, reader) = await start()
        let lifts = try #require(stores.ask.liftsOnPhone("squat 3x5 at 100 kg, then box jump"))
        #expect(lifts.map(\.name) == ["Squat", "Box Jump"] && lifts[0].sets.count == 3 && lifts[0].sets[0].kg == 100 && lifts[1].sets.isEmpty)
        #expect(stores.ask.liftsOnPhone("add bench press")?.map(\.name) == ["Bench Press"])
        #expect(stores.ask.liftsOnPhone("I did something with a rope") == nil && stores.ask.liftsOnPhone("  ") == nil && reader.read.isEmpty)
    }

    @Test func `Planned sets stay apart from the ones that were done, also after a restart`() throws {
        let logger = WorkoutLoggerService.open()
        func exercise(_ name: String, _ muscle: String) -> Exercise { Exercise(id: UUID(), name: name, muscle_group: muscle, category: "compound", is_default: false, created_by: nil) }
        let bench = exercise("Bench Press", "chest")
        logger.add([(bench, SetTarget(sets: 4, reps: 6)), (exercise("Dip", "triceps"), nil), (bench, nil)])
        #expect(logger.exercises.count == 2 && logger.exercises.allSatisfy(\.sets.isEmpty))
        let next = WorkoutLoggerService.open()
        next.restore(try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(logger.snapshot)))
        #expect(next.exercises.map(\.target) == [SetTarget(sets: 4, reps: 6), nil])
        next.nameFromExercises()
        #expect(next.sessionName == SessionName.open)
        for item in next.exercises { item.sets.append(LoggedSet(id: UUID(), weightText: "100", repsText: "5", isWarmup: false, isEachHand: false)) }
        next.nameFromExercises()
        #expect(next.sessionName == "Push")
        let own = WorkoutLoggerService(name: "Friday", workoutType: "lift")
        own.nameFromExercises()
        #expect(own.sessionName == "Friday")
    }

    @Test func `The shelf shows a stored exercise once and offers the rest of the library`() throws {
        let own = Exercise(id: UUID(), name: "box jump", muscle_group: "quads", category: "bodyweight", is_default: false, created_by: UUID())
        let items = ExerciseShelf.items([own]), jumps = items.filter { ExerciseName.key($0.name) == ExerciseName.key("Box Jump") }
        #expect(jumps.count == 1 && jumps.first?.stored?.id == own.id && jumps.first?.kind == .plyometric)
        #expect(!items.contains { $0.name == "Bench Press" }, "Its row is on the server, and this phone doesn't know the ID")
        #expect(items.count > 250 && Set(items.map(\.id)).count == items.count)
        let account = UUID()
        #expect(ExerciseLibrary.id("Box Jump", account) == ExerciseLibrary.id(" box jumps", account) && ExerciseLibrary.id("Box Jump", account) != ExerciseLibrary.id("Box Jump", UUID()))
    }
}
