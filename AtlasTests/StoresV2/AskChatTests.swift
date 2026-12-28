import Foundation
import Testing
@testable import Atlas

/// What the chat does around a question: logging, the history on this phone, permissions and the introduction.
@MainActor @Suite struct AskChatTests {
    /// Plays the reader of logs and the assistant, and keeps what each one got.
    private final class Reader {
        var replies: [Result<String, AskStore.Failure>] = []
        var answers: [String] = []
        private(set) var read: [LogRequest] = []
        private(set) var asked: [AskRequest] = []

        func take(_ request: LogRequest) throws -> String { read.append(request); return try replies.removeFirst().get() }
        func answer(_ request: AskRequest) throws -> AskReply {
            asked.append(request)
            guard !answers.isEmpty else { throw AskStore.Failure.unavailable }
            return AskReply(content: [.object(["type": .string("text"), "text": .string(answers.removeFirst())])], stopReason: "end_turn")
        }
    }

    private func start(_ rig: Rig, asking: Bool = true) async -> (AthleteStores, Reader) {
        let stores = rig.stores(), reader = Reader()
        await stores.refresh()
        stores.ask.read = { try reader.take($0) }
        stores.ask.send = { try reader.answer($0) }
        if asking { stores.ask.allow(asking: true) }
        return (stores, reader)
    }

    @discardableResult private func say(_ stores: AthleteStores, _ text: String, _ kind: LogKind? = nil, photo: Data? = nil) async -> AskStore.State {
        stores.ask.say(AskMessage(text: text, kind: kind, photo: photo))
        await stores.ask.settle()
        return stores.ask.state
    }

    private func entries(_ state: AskStore.State) throws -> [AskEntry] {
        guard case .answered(let answer) = state else { Issue.record("\(state)"); throw CancellationError() }
        return answer.entries
    }

    private let eggs = #"{"entries": [{"kind": "food", "date": "2026-12-14", "name": "2 eggs", "calories": 143, "protein_g": 12.6, "carbs_g": 0.7, "fat_g": 9.5, "meal": "breakfast", "time": "07:30"}]}"#
    private func legs(_ time: String = #""minutes": 50,"#, name: String = "Squat") -> String {
        #"{"entries": [{"kind": "workout", "date": "2026-12-14", "title": "Legs", "sport": "lifting", \#(time) "exercises": [{"name": "\#(name)", "muscle": "quads", "sets": [{"count": 3, "reps": 5, "weight": 100, "unit": "kg"}]}]}]}"#
    }

    // MARK: - Logging

    @Test func `A meal is read, checked and saved with its own time`() async throws {
        let (stores, reader) = await start(Rig())
        reader.replies = [.success(eggs)]
        let found = try entries(await say(stores, "Had 2 eggs at half past seven"))
        #expect(found.count == 1 && stores.fuel.meals.isEmpty && reader.asked.isEmpty)
        #expect(reader.read[0].text.contains("Had 2 eggs at half past seven") && reader.read[0].photo == nil)
        try await stores.ask.confirm(found)
        let meal = try #require(stores.fuel.meals.first)
        #expect(meal.kcal == 143 && meal.mealType == "breakfast" && meal.id == found[0].id)
        #expect(Calendar.current.dateComponents([.hour, .minute], from: meal.date) == DateComponents(hour: 7, minute: 30) || meal.date <= noon)
        #expect(stores.ask.turns.last?.saved == [found[0].id])
    }

    @Test func `A short entry needs no permission and no connection`() async throws {
        let (stores, reader) = await start(Rig(), asking: false)
        let found = try entries(await say(stores, "water 500 ml"))
        #expect(found.map(\.what) == [.drink(.water, amount: 500)] && reader.read.isEmpty)
        try await stores.ask.confirm(found)
        #expect(stores.fuel.total(.water) == 500)
        // Anything the phone can't read waits for the permission, and then goes on by itself.
        #expect(await say(stores, "Had 2 eggs and toast") == .needsConsent && reader.read.isEmpty && stores.ask.pending?.text == "Had 2 eggs and toast")
        stores.ask.allow(asking: true)
        reader.replies = [.success(eggs)]
        stores.ask.sayAgain()
        await stores.ask.settle()
        #expect(try entries(stores.ask.state).count == 1)
    }

    @Test func `A workout asks for its length and is saved once`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 2)
        let (stores, reader) = await start(rig), before = stores.history.current.workouts.count
        reader.replies = [.success(legs("", name: "Back Squat"))]
        var found = try entries(await say(stores, "Squatted 3x5 at 100 kg, then went home"))
        guard case .workout(var workout) = found[0].what else { Issue.record("No workout"); return }
        #expect(workout.gap == .duration && workout.lifts[0].exercise == squat.id)
        try await stores.ask.confirm(found)
        #expect(!stores.ask.saved.contains(found[0].id))
        workout.seconds = 3_000
        found[0].what = .workout(workout)
        stores.ask.change(found[0])
        try await stores.ask.confirm(try entries(stores.ask.state))
        try await stores.ask.confirm(try entries(stores.ask.state))
        for _ in 0..<50 where stores.history.current.workouts.count == before { try await Task.sleep(for: .milliseconds(10)) }
        #expect(stores.history.current.workouts.count == before + 1)
        #expect(stores.history.current.sets.count { $0.workout == found[0].id && $0.kg == 100 && $0.reps == 5 } == 3)
    }

    @Test func `An exercise that is new to Atlas is made first, and offline the entry stays`() async throws {
        let (stores, reader) = await start(Rig()), made = UUID()
        reader.replies = [.success(legs(name: "Belt Squat"))]
        let found = try entries(await say(stores, "Belt squat 3x5 at 100 kg, 50 min, felt good"))
        stores.ask.findExercises = { _ in throw AskStore.Failure.offline }
        await #expect(throws: AskStore.Failure.offline) { try await stores.ask.confirm(found) }
        #expect(try stores.ask.saved.isEmpty && entries(stores.ask.state) == found)
        var names: [String] = []
        stores.ask.findExercises = { wanted in names = wanted.map(\.name); return [made] }
        try await stores.ask.confirm(found)
        #expect(names == ["Belt Squat"] && stores.ask.saved == [found[0].id])
    }

    @Test func `A photo goes to the reader and is never written down`() async throws {
        let rig = Rig()
        let (stores, reader) = await start(rig), photo = Data("a photo of lunch".utf8)
        reader.replies = [.success(eggs)]
        _ = try entries(await say(stores, "", .food, photo: photo))
        #expect(reader.read[0].photo == photo && stores.ask.photos.values.first == photo)
        let body = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(reader.read[0]))
        #expect(body["messages"]?.list?.first?["content"]?.list?.first?["source"]?["data"] == .string(photo.base64EncodedString()) && body["tool_set"] == nil && body["model"] == .string(ClaudeModel.quick))
        await stores.ask.past.settle()
        #expect(!String(decoding: try JSONEncoder().encode(stores.ask.past.threads), as: UTF8.self).contains(photo.base64EncodedString()))
    }

    @Test func `Words that hold nothing to log become a question, unless a kind was picked`() async throws {
        let (stores, reader) = await start(Rig())
        reader.replies = [.success(#"{"entries": []}"#), .success(#"{"entries": []}"#)]
        reader.answers = ["Rest more."]
        _ = await say(stores, "I slept so badly after all that coffee")
        #expect(reader.asked.count == 1)
        guard case .answered(let answer) = await say(stores, "my dog", .food) else { Issue.record("No answer"); return }
        #expect(answer.missing == [.nothingToLog(.food)] && answer.entries.isEmpty && reader.asked.count == 1)
    }

    @Test func `A failed entry can be sent again`() async throws {
        let (stores, reader) = await start(Rig())
        reader.replies = [.failure(.offline), .success("half a {"), .success(eggs)]
        #expect(await say(stores, "Had 2 eggs and toast") == .failed(.offline))
        stores.ask.sayAgain()
        await stores.ask.settle()
        #expect(stores.ask.state == .failed(.unavailable))
        stores.ask.sayAgain()
        await stores.ask.settle()
        #expect(try entries(stores.ask.state).count == 1 && stores.ask.turns.count == 1)
    }

    @Test func `One tap logs a drink, and Undo takes it out again`() async throws {
        let (stores, _) = await start(Rig(), asking: false)
        stores.ask.add(.drink(.caffeine, amount: 95), named: "A coffee")
        #expect(stores.fuel.total(.caffeine) == 95)
        let entry = try #require(try entries(stores.ask.state).first)
        try await stores.ask.undo(entry)
        #expect(stores.fuel.total(.caffeine) == 0 && stores.ask.saved.isEmpty && stores.ask.turns.last?.saved == nil)
        stores.ask.add(.night(hours: 7), named: "Slept 7 h")
        #expect(stores.recovery.typedNight(on: noon)?.hours == 7)
        try await stores.ask.undo(try #require(stores.ask.turns.last?.entries.first))
        #expect(stores.recovery.typedNight(on: noon) == nil)
    }

    @Test func `Removing the last entry takes the message with it`() async throws {
        let (stores, reader) = await start(Rig())
        reader.replies = [.success(eggs)]
        let found = try entries(await say(stores, "Had 2 eggs and toast"))
        stores.ask.drop(found[0].id)
        #expect(stores.ask.state == .idle && stores.ask.turns.isEmpty && stores.ask.past.threads.isEmpty && stores.fuel.meals.isEmpty)
    }

    @Test func `A meal can be undone too`() async throws {
        let (stores, reader) = await start(Rig())
        reader.replies = [.success(eggs)]
        let found = try entries(await say(stores, "Had 2 eggs and toast"))
        try await stores.ask.confirm(found)
        await stores.sync.settle()
        try await stores.ask.undo(found[0])
        #expect(stores.fuel.meals.isEmpty)
    }

    @Test func `A workout told to the assistant goes to the reader`() async throws {
        let (stores, reader) = await start(Rig())
        reader.answers = ["{workout}"]
        reader.replies = [.success(legs())]
        _ = try entries(await say(stores, "Leg day is over, five heavy triples"))
        #expect(reader.asked.count == 1 && reader.read.count == 1 && stores.ask.turns.count == 1)
    }

    @Test func `General knowledge says so and shows no invented numbers`() async throws {
        let (stores, reader) = await start(Rig())
        reader.answers = ["{general}Start with easy movement, then lighter sets."]
        guard case .answered(let answer) = await say(stores, "How do I warm up?") else { Issue.record("No answer"); return }
        #expect(answer.isGeneral == true && answer.pieces == [.text("Start with easy movement, then lighter sets.")])
    }

    // MARK: - The history on this phone

    @Test func `Conversations come back after a restart, without what the assistant thought`() async throws {
        let rig = Rig()
        let (stores, reader) = await start(rig)
        reader.answers = ["You have no goals.", "Still none."]
        _ = await say(stores, "What are my goals?")
        await stores.ask.past.settle()
        let again = rig.stores()
        await again.refresh()
        await again.ask.past.load()
        let thread = try #require(again.ask.past.threads.first)
        #expect(again.ask.past.threads.count == 1 && thread.title == "What are my goals?" && again.ask.turns.isEmpty)
        // Going on tells the assistant what was asked before, and starts with a clean sheet.
        again.ask.send = { try reader.answer($0) }
        again.ask.open(thread)
        #expect(again.ask.turns == thread.turns)
        _ = await say(again, "And now?")
        let sent = String(decoding: try JSONEncoder().encode(try #require(reader.asked.last)), as: UTF8.self)
        #expect(sent.contains("What are my goals?") && !sent.contains("You have no goals.") && reader.asked.last?.messages.count == 1)
        #expect(again.ask.past.threads.count == 1 && again.ask.past.threads[0].turns.count == 2)
    }

    @Test func `Nothing is kept when the person doesn't want it, and deleting is final`() async throws {
        let rig = Rig()
        let (stores, reader) = await start(rig)
        reader.answers = ["None.", "None.", "None."]
        _ = await say(stores, "What are my goals?")
        stores.ask.startOver()
        stores.ask.past.turn(on: false)
        _ = await say(stores, "And my races?")
        #expect(stores.ask.past.threads.map(\.title) == ["What are my goals?"])
        stores.ask.past.removeAll()
        await stores.ask.past.settle()
        let again = rig.stores()
        await again.ask.past.load()
        #expect(again.ask.past.threads.isEmpty && !again.ask.past.isOn)
    }

    @Test func `Failures and warning signs are never kept`() async throws {
        let (stores, _) = await start(Rig())
        #expect(await say(stores, "I have chest pain after my run") == .care(.heart))
        #expect(await say(stores, "What are my goals?") == .failed(.unavailable))
        #expect(stores.ask.past.threads.isEmpty)
    }

    @Test func `Opening the chat again starts with the log, unless something waits`() async throws {
        let (stores, reader) = await start(Rig())
        reader.replies = [.success(eggs)]
        let found = try entries(await say(stores, "Had 2 eggs and toast"))
        stores.ask.startFreshIfDone()
        #expect(stores.ask.turns.count == 1)
        try await stores.ask.confirm(found)
        stores.ask.startFreshIfDone()
        #expect(stores.ask.turns.isEmpty && stores.ask.state == .idle && stores.ask.past.threads.count == 1)
    }

    @Test func `A long conversation goes on, and only the assistant starts with a clean sheet`() async throws {
        let (stores, reader) = await start(Rig())
        reader.answers = Array(repeating: "None.", count: AskStore.questions + 1)
        for number in 0...AskStore.questions { _ = await say(stores, "What about goal \(number)?") }
        #expect(stores.ask.turns.count == AskStore.questions + 1 && reader.asked.last?.messages.count == 1 && reader.asked.dropLast().last?.messages.count == AskStore.questions * 2 - 1)
    }

    // MARK: - What may be sent

    @Test func `The profile goes out only with its own permission`() async throws {
        let rig = Rig()
        let (stores, reader) = await start(rig)
        stores.preferences.change { $0.sex = .female; $0.birthYear = 1999 }
        stores.ask.aim = "run faster"
        reader.answers = ["None.", "None."]
        _ = await say(stores, "What are my goals?")
        stores.ask.startOver()
        stores.ask.allow(profile: true)
        _ = await say(stores, "What are my goals?")
        let sent = try reader.asked.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }
        #expect(!sent[0].contains("1999") && sent[1].contains("born in 1999") && sent[1].contains("run faster"))
        // Taking back the first permission takes the others with it, and all of it survives a restart.
        stores.ask.allow(asking: false)
        #expect(stores.ask.profileAllowed == nil && rig.stores().ask.profileAllowed == nil && rig.stores().ask.aim == "run faster")
    }

    @Test func `The introduction comes once`() async {
        let rig = Rig()
        #expect(rig.stores().ask.introducedOn == nil)
        rig.stores().ask.finishIntroduction()
        let again = rig.stores()
        #expect(again.ask.introducedOn != nil)
        again.ask.introduceAgain()
        #expect(rig.stores().ask.introducedOn == nil)
    }
}
