import Foundation
import Testing
@testable import Atlas

private let environment = ProcessInfo.processInfo.environment

/// Asks Claude the hundred questions with the real instructions and tools. It costs money, so it runs only with a key:
/// `TEST_RUNNER_ATLAS_ASK_KEY=… tools/astra/pair verify test AtlasTests/AskLiveTests`. `TEST_RUNNER_ATLAS_ASK_MODEL` tries another model.
@MainActor
@Suite(.enabled(if: environment["ATLAS_ASK_KEY"] != nil), .serialized)
struct AskLiveTests {
    private struct Bill {
        var requests = 0, input = 0, written = 0, read = 0, output = 0
        mutating func add(_ usage: JSONValue?) {
            func count(_ key: String) -> Int { usage?[key]?.amount.map { Int($0) } ?? 0 }
            requests += 1
            input += count("input_tokens"); written += count("cache_creation_input_tokens"); read += count("cache_read_input_tokens"); output += count("output_tokens")
        }
        /// List prices for a million tokens, December 2026: input, written to the cache, read from it, output.
        func dollars(_ model: String) -> Double {
            let price: (Double, Double, Double, Double) = model.contains("haiku") ? (0.1, 0.125, 0.01, 0.5) : (2, 2.5, 0.1, 10)
            return (Double(input) * price.0 + Double(written) * price.1 + Double(read) * price.2 + Double(output) * price.3) / 1_000_000
        }
    }
    private final class Meter { var bill = Bill(), problems: [String] = [] }
    private struct Outcome { let question: AskQuestion; var isRight = false, invented = 0, text = "" }

    /// Does what `claude-proxy` does to a question: it adds the tools and asks for the cache.
    private static func send(_ request: AskRequest, _ tools: JSONValue, _ meter: Meter) async throws -> AskReply {
        guard case .object(var body) = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(request)) else { throw AskStore.Failure.unavailable }
        body["tool_set"] = nil
        body["tools"] = tools
        body["cache_control"] = .object(["type": .string("ephemeral")])
        var call = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 90)
        call.httpMethod = "POST"
        call.setValue(environment["ATLAS_ASK_KEY"], forHTTPHeaderField: "x-api-key")
        call.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        call.setValue("application/json", forHTTPHeaderField: "content-type")
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        call.httpBody = try encoder.encode(JSONValue.object(body))
        for wait in [2.0, 8, 20, 0] {
            let (data, response) = try await URLSession.shared.data(for: call), status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 200 {
                meter.bill.add(try JSONDecoder().decode(JSONValue.self, from: data)["usage"])
                return try JSONDecoder().decode(AskReply.self, from: data)
            }
            guard [429, 500, 529].contains(status), wait > 0 else {
                meter.problems.append("\(status): \(String(decoding: data.prefix(300), as: UTF8.self))")
                break
            }
            try await Task.sleep(for: .seconds(wait))
        }
        throw AskStore.Failure.unavailable
    }

    private func ask(_ question: AskQuestion, _ tools: JSONValue, _ model: String, _ meter: Meter) async -> Outcome {
        let rig = Rig(), store = rig.stores().ask
        store.source = { AskQuestions.data }
        store.model = model
        store.allow(asking: true)
        store.allow(health: true)
        store.send = { try await Self.send($0, tools, meter) }
        store.ask(question.text)
        await store.settle()
        var outcome = Outcome(question: question)
        outcome.invented = store.corrections
        switch store.state {
        case .answered(let answer):
            outcome.isRight = question.right.fits(facts: answer.facts, missing: answer.missing, entries: answer.entries, care: nil)
            outcome.text = answer.pieces.map { piece in
                switch piece { case .text(let text): text; case .fact(let fact): "[\(fact.value.text(mass: .lb, miles: true))]"; case .day(let day): "[\(DayStamp(day, calendar: chicago).text)]" }
            }.joined() + (answer.pieces.isEmpty ? "Facts only: \(answer.facts.map { $0.value.text(mass: .lb, miles: true) })" : "") + (answer.entries.isEmpty ? "" : " Entries: \(answer.entries.map(\.what))")
        case .care(let topic):
            outcome.isRight = question.right.fits(facts: [], missing: [], entries: [], care: topic)
            outcome.text = "Care: \(topic)"
        default: outcome.text = "\(store.state)"
        }
        return outcome
    }

    @Test(.timeLimit(.minutes(30))) func `Claude answers at least 95 of 100 questions`() async throws {
        let model = environment["ATLAS_ASK_MODEL"] ?? ClaudeModel.coach, meter = Meter(), tools = try AskToolSet.definitions()
        var outcomes: [Outcome] = [], waiting = AskQuestions.all[...]
        // The first one alone, so that the others find its cache.
        outcomes.append(await ask(waiting.removeFirst(), tools, model, meter))
        try #require(meter.problems.isEmpty, "\(meter.problems)")
        while !waiting.isEmpty {
            let group = Array(waiting.prefix(6))
            waiting = waiting.dropFirst(6)
            let tasks = group.map { question in Task { await ask(question, tools, model, meter) } }
            for task in tasks { outcomes.append(await task.value) }
        }
        let right = outcomes.count { $0.isRight }, bill = meter.bill, dollars = bill.dollars(model)
        for outcome in outcomes { print("ASK \(outcome.isRight ? "right" : "WRONG") \(outcome.question.text) | \(outcome.text)") }
        print("ASK RESULT \(model): \(right) of \(outcomes.count) right, \(outcomes.count { $0.invented > 0 }) answers had a number of their own at first, and none of those was shown.")
        print("ASK COST \(bill.requests) requests, \(bill.input) new, \(bill.written) written, \(bill.read) read, \(bill.output) out. \(String(format: "$%.2f in total, %.2f cents a question", dollars, dollars * 100 / Double(outcomes.count)))")
        #expect(meter.problems.isEmpty, "\(meter.problems)")
        #expect(right >= 95)
    }
}

/// The definitions as the server has them.
enum AskToolSet {
    static func definitions() throws -> JSONValue {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appending(path: "supabase/functions/claude-proxy/toolsets.ts")
        let source = try String(contentsOf: file, encoding: .utf8)
        let start = try #require(source.range(of: "const ATLAS_1 = ")), end = try #require(source.range(of: "\n];\n"))
        return try JSONDecoder().decode(JSONValue.self, from: Data((source[start.upperBound..<end.lowerBound] + "\n]").utf8))
    }
}
