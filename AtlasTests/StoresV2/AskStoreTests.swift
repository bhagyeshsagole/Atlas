import Foundation
import Testing
@testable import Atlas

@MainActor @Suite struct AskStoreTests {
    /// Answers with a script and keeps what was sent.
    private final class Assistant {
        var replies: [(AskRequest) throws -> AskReply] = []
        private(set) var sent: [AskRequest] = []

        func answer(_ request: AskRequest) throws -> AskReply {
            sent.append(request)
            guard !replies.isEmpty else { throw AskStore.Failure.unavailable }
            return try replies.removeFirst()(request)
        }

        func says(_ text: String) { replies.append { _ in try Self.reply("end_turn", [["type": "text", "text": text]]) } }
        func calls(_ name: String, _ input: [String: Any]) {
            let id = "toolu_\(replies.count)"
            replies.append { _ in try Self.reply("tool_use", [["type": "thinking", "thinking": "", "signature": "Eq/+=\(id)"], ["type": "tool_use", "id": id, "name": name, "input": input]]) }
        }
        func stops(_ reason: String) { replies.append { _ in try Self.reply(reason, [["type": "text", "text": "Half a"]]) } }
        func fails(_ failure: AskStore.Failure) { replies.append { _ in throw failure } }

        static func reply(_ reason: String, _ content: [[String: Any]]) throws -> AskReply {
            try JSONDecoder().decode(AskReply.self, from: JSONSerialization.data(withJSONObject: ["content": content, "stop_reason": reason, "usage": ["input_tokens": 10]] as [String: Any]))
        }
    }

    private func start(_ rig: Rig, asking: Bool = true, health: Bool = false) async -> (AthleteStores, Assistant) {
        let stores = rig.stores(), assistant = Assistant()
        await stores.refresh()
        stores.ask.send = { try assistant.answer($0) }
        if asking { stores.ask.allow(asking: true) }
        if health { stores.ask.allow(health: true) }
        return (stores, assistant)
    }

    private func ask(_ stores: AthleteStores, _ question: String) async -> AskStore.State {
        stores.ask.ask(question)
        await stores.ask.settle()
        return stores.ask.state
    }

    private func answer(_ state: AskStore.State) throws -> AskAnswer {
        guard case .answered(let answer) = state else { Issue.record("\(state)"); throw CancellationError() }
        return answer
    }

    /// Everything a request holds, as text.
    private func text(_ request: AskRequest) throws -> String { String(decoding: try JSONEncoder().encode(request), as: UTF8.self) }

    @Test func `A question reads the phone and shows only numbers from there`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 14)
        let (stores, assistant) = await start(rig)
        assistant.calls("exercise", ["name": "squat", "from": "2026-09-01", "to": "2026-12-14"])
        assistant.says("Your best estimate is {f4}, after {f1} sessions.")
        let answer = try answer(await ask(stores, "How is my squat?"))
        #expect(answer.facts.map(\.id) == ["f4", "f1"] && answer.pieces.count == 5 && answer.missing.isEmpty)
        #expect(answer.facts[0].place == .feature(.exercise(squat.id)))

        // The assistant's block goes back as it came, with its thinking.
        let sent = assistant.sent[1].messages
        #expect(sent.count == 3 && sent[1]["content"]?.list?.first?["signature"] == .string("Eq/+=toolu_0"))
        #expect(sent[2]["content"]?.list?.first?["tool_use_id"] == .string("toolu_0"))
        // Later requests only add to earlier ones.
        #expect(Array(sent.prefix(1)) == assistant.sent[0].messages && assistant.sent[0].system == assistant.sent[1].system)
        #expect(assistant.sent[0].toolSet == "atlas-1" && !assistant.sent[0].system.contains("2026-12"))
        let body = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(assistant.sent[0]))
        #expect(body["tool_set"] == .string("atlas-1") && body["tools"] == nil && body["output_config"]?["effort"] == .string("low") && body["max_tokens"] == .int(3_000))
    }

    @Test func `An invented number gets one more try, and then the facts stand alone`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 4)
        let (stores, assistant) = await start(rig)
        assistant.calls("exercise", ["name": "squat", "from": "2026-11-01", "to": "2026-12-14"])
        assistant.says("You squatted 300 pounds.")
        assistant.says("Your heaviest set is {f2}.")
        #expect(try answer(await ask(stores, "How strong am I?")).facts.map(\.id) == ["f2"])
        #expect(try text(assistant.sent[2]).contains("300") && assistant.sent[2].messages.count == 5)

        assistant.calls("exercise", ["name": "squat", "from": "2026-11-01", "to": "2026-12-14"])
        assistant.says("Around 300.")
        assistant.says("Around three hundred.")
        let second = try answer(await ask(stores, "And really?"))
        #expect(second.pieces.isEmpty && !second.facts.isEmpty && second.facts.allSatisfy { $0.id != "f2" } && stores.ask.earlier.count == 1)
    }

    @Test func `Nothing is sent without the consent, and body data needs its own`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 4)
        let (stores, assistant) = await start(rig, asking: false)
        #expect(await ask(stores, "How did I sleep?") == .needsConsent && assistant.sent.isEmpty)
        stores.ask.allow(asking: true)
        stores.fuel.logWeight(kg: 81.7)
        assistant.calls("query", ["metric": "body_weight", "from": "2026-12-01", "to": "2026-12-14", "by": "day"])
        assistant.says("You haven't allowed Atlas to send your weight.")
        let answer = try answer(await ask(stores, "What do I weigh?"))
        #expect(answer.missing == [.healthNotShared] && answer.facts.isEmpty)
        for request in assistant.sent { #expect(try !text(request).contains("180")) }

        stores.ask.allow(health: true)
        assistant.calls("query", ["metric": "body_weight", "from": "2026-12-01", "to": "2026-12-14", "by": "day"])
        assistant.says("You weigh {f3}.")
        #expect(try self.answer(await ask(stores, "What do I weigh now?")).facts.first?.value.amount == 81.7)
        // Taking it back clears the conversation that has the numbers, and both choices survive a restart.
        stores.ask.allow(health: false)
        #expect(stores.ask.state == .idle && stores.ask.earlier.isEmpty)
        let again = rig.stores()
        #expect(again.ask.askingAllowed != nil && again.ask.healthAllowed == nil)
    }

    @Test func `A workout that only Apple Health knows stays here without the consent`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 2)
        let id = UUID(), start = noon.days(-1)
        await rig.backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "run", startedAt: start, durationSeconds: 1_800, appleHealthId: UUID().uuidString)], adding: ["user_id": me.uuidString])
        let (stores, _) = await self.start(rig)
        #expect(!stores.ask.data().workouts.contains { $0.id == id } && stores.ask.data().workouts.count == 2)
        stores.ask.allow(health: true)
        #expect(stores.ask.data().workouts.contains { $0.id == id })
    }

    @Test func `Entries wait for the tap and are saved once`() async throws {
        let rig = Rig()
        let (stores, assistant) = await start(rig)
        let none: [String: Any] = ["name": NSNull(), "amount": NSNull(), "unit": NSNull(), "calories": NSNull(), "protein_g": NSNull(), "carbs_g": NSNull(), "fat_g": NSNull(), "tag": NSNull(), "date": "2026-12-14"]
        assistant.calls("propose_entries", ["entries": [none.merging(["kind": "food", "name": "3 eggs", "calories": 215, "protein_g": 18.9, "carbs_g": 1, "fat_g": 14]) { $1 }, none.merging(["kind": "caffeine", "amount": 95, "unit": "mg"]) { $1 }, none.merging(["kind": "sleep"]) { $1 }]])
        assistant.says("Check these entries.")
        var entries = try answer(await ask(stores, "3 eggs, coffee, slept badly")).entries
        #expect(entries.count == 3 && stores.fuel.meals.isEmpty && stores.fuel.drinks.isEmpty)
        stores.ask.save(entries)
        stores.ask.save(entries)
        #expect(stores.fuel.meals.map(\.name) == ["3 eggs"] && stores.fuel.meals.first?.kcal == 215 && stores.fuel.total(.caffeine) == 95)
        // A bad night has no hours yet, so it isn't saved.
        #expect(stores.recovery.typedNight(on: noon) == nil && !stores.ask.saved.contains(entries[2].id))
        entries[2].what = .night(hours: 5)
        stores.ask.save(entries)
        #expect(stores.recovery.typedNight(on: noon)?.hours == 5 && stores.fuel.total(.caffeine) == 95)
    }

    @Test func `A failed question leaves the conversation as it was`() async throws {
        let rig = Rig()
        await seedSquats(rig.backend, weeks: 4)
        let (stores, assistant) = await start(rig)
        assistant.calls("goals", [:])
        assistant.says("You have no goals.")
        _ = await ask(stores, "What are my goals?")
        for (failure, reason) in [(AskStore.Failure.offline, nil), (.dailyLimit, nil), (.declined, "refusal"), (.unavailable, "max_tokens")] as [(AskStore.Failure, String?)] {
            assistant.calls("goals", [:])
            if let reason { assistant.stops(reason) } else { assistant.fails(failure) }
            #expect(await ask(stores, "Again?") == .failed(failure))
        }
        assistant.says("Still none.")
        _ = try answer(await ask(stores, "And now?"))
        // Four messages of the first question, and the new one. Nothing of the failed ones.
        #expect(assistant.sent.last?.messages.count == 5)
    }

    @Test func `A reply that broke its schema is dropped, and five rounds are the end`() async throws {
        let rig = Rig()
        let (stores, assistant) = await start(rig)
        assistant.stops("schema_enforcement_failed")
        assistant.says("There is nothing yet.")
        _ = try answer(await ask(stores, "Anything?"))
        #expect(assistant.sent[0].messages == assistant.sent[1].messages)
        for _ in 0..<9 { assistant.calls("goals", [:]) }
        #expect(await ask(stores, "Forever?") == .failed(.unavailable) && assistant.sent.count == 7)
    }

    @Test func `Warning signs get help and no advice`() async throws {
        let rig = Rig()
        let (stores, assistant) = await start(rig)
        #expect(await ask(stores, "I have chest pain after my run") == .care(.heart) && assistant.sent.isEmpty)
        assistant.calls("needs_care", ["topic": "medicine"])
        #expect(await ask(stores, "Should I double my dose?") == .care(.medicine))
        // Its messages are gone, because a call without a result would break the next question.
        assistant.says("Nothing logged yet.")
        _ = await ask(stores, "What did I log?")
        #expect(assistant.sent.last?.messages.count == 1)
    }

    @Test func `Stopping goes back to the last answer`() async throws {
        let rig = Rig()
        let (stores, assistant) = await start(rig)
        assistant.says("Nothing yet.")
        let first = await ask(stores, "Anything?")
        stores.ask.send = { _ in try await Task.sleep(for: .seconds(30)); throw AskStore.Failure.unavailable }
        stores.ask.ask("Slow one")
        #expect(stores.ask.state == .working(nil))
        stores.ask.stop()
        await stores.ask.settle()
        #expect(stores.ask.state == first && stores.ask.earlier.isEmpty)
    }

    @Test func `A new question right after a stopped one keeps its place`() async throws {
        let rig = Rig()
        let (stores, assistant) = await start(rig)
        // The first one answers late, after the second one has begun.
        stores.ask.send = { request in
            if assistant.sent.isEmpty, (try? self.text(request).contains("Slow one")) == true { try? await Task.sleep(for: .milliseconds(80)); throw AskStore.Failure.offline }
            return try assistant.answer(request)
        }
        stores.ask.ask("Slow one")
        try await Task.sleep(for: .milliseconds(10))
        stores.ask.stop()
        assistant.says("Nothing yet.")
        let second = await ask(stores, "Quick one")
        try await Task.sleep(for: .milliseconds(120))
        #expect(try answer(second).question == "Quick one" && stores.ask.state == second)
        assistant.says("Still nothing.")
        _ = await ask(stores, "Third one")
        let last = try #require(assistant.sent.last)
        #expect(try !text(last).contains("Slow one") && last.messages.count == 3)
    }

    @Test func `A question waits for days that are still being worked out`() async throws {
        let (stores, assistant) = await start(Rig(), health: true)
        await stores.days.settle()
        // Six typed nights, and the question comes in the same moment.
        for day in 8...13 { stores.recovery.saveNight(hours: 6.5, on: at(2026, 12, day)) }
        assistant.calls("query", ["metric": "sleep_hours", "from": "2026-12-08", "to": "2026-12-13", "by": "total"])
        assistant.says("You slept {f1} on average, over {f2} nights.")
        let answer = try answer(await ask(stores, "How did I sleep?"))
        #expect(answer.facts.map(\.value.amount) == [6.5, 6] && answer.missing.isEmpty)
    }

    @Test func `The preview assistant reaches every state of the page`() async throws {
        let stores = await PreviewScene.multiSport.stores()
        stores.ask.usePreviewAssistant(delay: .zero)
        #expect(await ask(stores, "Why am I tired this week?") == .needsConsent)
        stores.ask.allow(asking: true)
        stores.ask.allow(health: true)
        #expect(try answer(await ask(stores, "Why am I tired this week?")).facts.count == 2)
        #expect(try answer(await ask(stores, "3 eggs, coffee, slept badly")).entries.count == 3)
        #expect(try answer(await ask(stores, "What is my VO2 max?")).facts.isEmpty)
        let bare = try answer(await ask(stores, "Give me a number"))
        #expect(bare.pieces.isEmpty && !bare.facts.isEmpty)
        #expect(await ask(stores, "offline") == .failed(.offline))
        #expect(await ask(stores, "I have chest pain") == .care(.heart))
    }

    /// The definitions live on the server. A name that only one side knows would fail in front of the person.
    @Test func `The tool set of the server fits the tools of the app`() throws {
        let tools = try #require(try AskToolSet.definitions().list)
        #expect(tools.compactMap { $0["name"]?.text } == AskTools.Name.allCases.map(\.rawValue))
        func values(_ tool: AskTools.Name, _ path: [String]) -> Set<String> {
            let schema = tools.first { $0["name"]?.text == tool.rawValue }?["input_schema"], found = path.reduce(schema) { $0?[$1] }
            return Set((found?["enum"] ?? found?["anyOf"]?.list?.first?["enum"])?.list?.compactMap(\.text) ?? [])
        }
        for tool in [AskTools.Name.query, .compare, .explain] { #expect(values(tool, ["properties", "metric"]) == Set(AskMetric.allCases.map(\.rawValue))) }
        #expect(values(.care, ["properties", "topic"]) == Set(AskCare.allCases.map(\.rawValue)))
        #expect(values(.propose, ["properties", "entries", "items", "properties", "tag"]) == Set(JournalTag.allCases.map(\.rawValue)))
        #expect(values(.workouts, ["properties", "type"]) == Set(WorkoutTrackType.allCases.map(\.rawValue) + ["any", "triathlon"]))
        #expect(values(.query, ["properties", "by"]) == ["day", "week", "month", "total"])
    }

    @Test func `Replies of the server become reasons the page can explain`() {
        func failure(_ status: Int, _ body: String = "{}") -> AskStore.Failure { .init(ClaudeProxyError.httpError(statusCode: status, data: Data(body.utf8))) }
        #expect(failure(429, #"{"code":"daily_limit"}"#) == .dailyLimit && failure(429) == .busy && failure(503) == .busy && failure(401) == .signedOut && failure(400) == .unavailable && failure(502) == .unavailable)
        #expect(AskStore.Failure(URLError(.notConnectedToInternet)) == .offline && AskStore.Failure(URLError(.timedOut)) == .busy)
    }
}
