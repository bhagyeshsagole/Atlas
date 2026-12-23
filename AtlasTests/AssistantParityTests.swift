import Foundation
import os
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-300…303 AI requests and saved results", .serialized)
struct AssistantParityTests {
    private let account = UUID()
    private let exercise = UUID()

    private func reply(_ text: String) -> Data {
        (try? JSONSerialization.data(withJSONObject: ["content": [["type": "text", "text": text]]])) ?? Data()
    }

    private func service(_ server: StubServer, _ proxy: Proxy) -> AIService {
        AIService(supabase: server.client(), claudeProxy: proxy.client())
    }

    private var context: InsightContext {
        InsightContext(readinessScore: "green", rhr: 52, hrv: 71.5, sleepHours: nil, steps: 8000, todayWorkouts: [],
                       weeklyLifts: 3, weeklyRuns: 1, todayFoodLogs: [], nutritionGoals: nil)
    }

    private var sessions: [(date: Date, sets: [(weightLb: Double, reps: Int)])] {
        (0..<3).map { (Date(timeIntervalSince1970: Double($0) * 86_400), [(185, 5)]) }
    }

    // MARK: Daily insight

    @Test("Reading today's insight never calls the AI, even when there is none")
    func readOnly() async {
        let server = StubServer(), proxy = Proxy(.reply(200, reply("New")))
        defer { server.close() }
        server.on("/ai_insights") { _ in .json(200, "[]") }
        let service = service(server, proxy)
        #expect(await service.cachedDailyInsight(userId: account) == nil)
        server.on("/ai_insights") { _ in .json(200, #"[{"content":"Saved"}]"#) }
        #expect(await service.cachedDailyInsight(userId: account) == "Saved")
        #expect(proxy.requests.isEmpty)
        let query = server.calls(to: "/ai_insights").last?.query
        #expect(query?["user_id"] == "eq.\(account.atlasId)" && query?["insight_type"] == "eq.daily_mini")
        #expect(query?["generated_at"]?.contains("gte.") == true && query?["generated_at"]?.contains("lt.") == true)
    }

    @Test("Generating saves an object that can be searched, without meal text, and a second tap shares the request")
    func daily() async throws {
        let server = StubServer(), proxy = Proxy(.reply(200, reply("  Rest today.  ")), delay: .milliseconds(150))
        defer { server.close() }
        server.on("/ai_insights") { $0.method == "GET" ? .json(200, "[]") : .json(201, "") }
        let service = service(server, proxy)
        async let first = service.dailyMiniInsight(userId: account, context: context, forceRefresh: true)
        async let second = service.dailyMiniInsight(userId: account, context: context, forceRefresh: true)
        #expect(await [first, second] == ["Rest today.", "Rest today."])
        #expect(proxy.requests.count == 1)
        let saved = try #require(server.calls(to: "/ai_insights").first { $0.method == "POST" }).json
        let snapshot = try #require(saved["data_snapshot"] as? [String: Any])
        #expect(snapshot["hrv"] as? Double == 71.5 && snapshot["weekly_lifts"] as? Int == 3)
        #expect(snapshot["sleep_hours"] == nil)
        #expect(saved["user_id"] as? String == account.atlasId)
        #expect(await service.dailyMiniInsight(userId: account, context: context, forceRefresh: true) != nil)
        #expect(proxy.requests.count == 2)
    }

    @Test("A day in New York ends at local midnight")
    func localDay() async throws {
        let server = StubServer()
        defer { server.close() }
        server.on("/ai_insights") { _ in .json(200, "[]") }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
        let late = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 23, minute: 30)))
        _ = try await SavedInsights(supabase: server.client()).daily(for: account, on: late, calendar: calendar)
        let range = try #require(server.calls(to: "/ai_insights").first?.query["generated_at"])
        #expect(range.contains("gte.2026-12-22T05:00:00") && range.contains("lt.2026-12-23T05:00:00"))
    }

    // MARK: Exercise analysis

    @Test("An analysis stays on this device when the server refuses it, and only for its account")
    func analysis() async throws {
        let server = StubServer(), proxy = Proxy(.reply(200, reply("Add 5 lb.")))
        defer { server.close(); ProtectedFileStore.remove(key: SavedInsights.key(for: account)) }
        server.on("/ai_insights") {
            $0.method == "GET" ? .json(200, "[]") : .json(400, #"{"code":"23514","message":"violates check constraint"}"#)
        }
        let service = service(server, proxy)
        #expect(await service.fetchCachedExerciseInsight(exerciseId: exercise, userId: account) == nil)
        let text = await service.exerciseAnalysis(userId: account, exerciseId: exercise, exerciseName: "Bench Press",
                                                  sessions: sessions, lastSetDate: .now)
        #expect(text == "Add 5 lb.")
        let relaunched = self.service(server, proxy)
        #expect(await relaunched.fetchCachedExerciseInsight(exerciseId: exercise, userId: account)?.content == "Add 5 lb.")
        #expect(await relaunched.fetchCachedExerciseInsight(exerciseId: exercise, userId: UUID()) == nil)
        #expect(proxy.requests.count == 1)
        let row = try #require(server.calls(to: "/ai_insights").first { $0.method == "POST" }).json
        #expect((row["data_snapshot"] as? [String: String])?["exercise_id"] == exercise.atlasId)

        // The refresh button asks again and replaces the saved text.
        proxy.answer(.reply(200, reply("Hold at 185 lb.")))
        _ = await relaunched.exerciseAnalysis(userId: account, exerciseId: exercise, exerciseName: "Bench Press",
                                              sessions: sessions, lastSetDate: .now)
        #expect(await relaunched.fetchCachedExerciseInsight(exerciseId: exercise, userId: account)?.content == "Hold at 185 lb.")
        Drafts.erase(account)
        #expect(await relaunched.fetchCachedExerciseInsight(exerciseId: exercise, userId: account) == nil)
    }

    @Test("Another device reads the synced analysis with its date")
    func synced() async throws {
        let server = StubServer(), proxy = Proxy(.reply(200, reply("")))
        defer { server.close() }
        server.on("/ai_insights") { _ in .json(200, #"[{"content":"Synced","generated_at":"2026-12-20T10:00:00.5+00:00"}]"#) }
        let saved = await service(server, proxy).fetchCachedExerciseInsight(exerciseId: exercise, userId: account)
        #expect(saved?.content == "Synced")
        #expect(abs((saved?.date.timeIntervalSince1970 ?? 0) - 1_797_760_800.5) < 1)
        #expect(server.calls(to: "/ai_insights").first?.query["data_snapshot->>exercise_id"] == "eq.\(exercise.atlasId)")
    }

    @Test("Too few sessions send nothing")
    func tooFew() async {
        let server = StubServer(), proxy = Proxy(.reply(200, reply("x")))
        defer { server.close() }
        #expect(await service(server, proxy).exerciseAnalysis(userId: account, exerciseId: exercise, exerciseName: "Row",
                                                              sessions: Array(sessions.prefix(2)), lastSetDate: nil) == nil)
        #expect(proxy.requests.isEmpty)
    }

    // MARK: Transport

    @Test("A valid session is reused, and a 401 refreshes it once")
    func unauthorized() async throws {
        let proxy = Proxy(.reply(401, Data()))
        proxy.answerAfterRefresh(.reply(200, reply("Fine")))
        let data = try await proxy.client().invoke(Proxy.request)
        #expect(try AssistantReply.text(in: data) == "Fine")
        #expect(proxy.requests.map { $0.value(forHTTPHeaderField: "Authorization") } == ["Bearer a.b.old", "Bearer a.b.new"])
        #expect(proxy.refreshes == 1)
        _ = try await Proxy(.reply(200, reply("ok"))).client().invoke(Proxy.request)
    }

    @Test("A session that can't refresh stops after one request")
    func signedOut() async {
        let proxy = Proxy(.reply(401, Data()))
        proxy.refreshFails()
        await #expect(throws: ClaudeProxyError.self) { _ = try await proxy.client().invoke(Proxy.request) }
        #expect(proxy.requests.count == 1)
    }

    @Test("Rate limits, outages and timeouts are not repeated, and the log line leaves out the reply",
          arguments: [(Answer.reply(429, Data("rice and dal".utf8)), "HTTP 429"), (.reply(503, Data("rice and dal".utf8)), "HTTP 503"),
                      (.fail(.timedOut), "URLError -1001")])
    func failures(answer: Answer, summary: String) async {
        let proxy = Proxy(answer)
        do {
            _ = try await proxy.client().invoke(Proxy.request)
            Issue.record("Expected an error")
        } catch {
            #expect(ClaudeProxyError.summary(of: error) == summary)
        }
        #expect(proxy.requests.count == 1 && proxy.refreshes == 0)
        #expect((ClaudeProxyError.httpError(statusCode: 429, data: Data()) as NSError).code == 429)
    }

    // MARK: Decoding

    @Test("A workout is read from a code block, after a sentence and with numbers as text")
    func workout() async throws {
        let json = #"""
        Here is your workout: {"title":"Pull","workout_type":"lift","workout_subtype":"pull","exercises":[{"name":"Row","muscle_group":"back","sets":[
        {"set_number":1,"weight_lb":"135","weight_kg":0,"reps":"8"},{"weight_lb":145.5,"reps":6.0},{"is_bodyweight":true,"weight_lb":10,"reps":12},
        {"hold_duration_seconds":"45","reps":"8-10"}]}]} Enjoy!
        """#
        for text in [json, "```json\n" + json + "\n```"] {
            let parsed = try #require(AssistantReply.workout(in: text))
            #expect(parsed.title == "Pull" && parsed.workoutSubtype == "pull")
            let sets = parsed.exercises[0].sets
            #expect(sets.map(\.weightLb) == [135, 145.5, nil, nil])
            #expect(sets.map(\.weightKg) == [nil, nil, nil, nil])
            #expect(sets.map(\.reps) == [8, 6, 12, nil])
            #expect(sets.map(\.setNumber) == [1, 2, 3, 4])
            #expect(sets.map(\.holdDurationSeconds) == [nil, nil, nil, 45])
        }
        let parser = WorkoutParserService(supabase: StubServer().client(), claudeProxy: Proxy(.reply(200, reply(json))).client())
        #expect(await parser.parseWorkoutText("rows")?.exercises.count == 1)
        #expect(await parser.parseStretchTemplatePrompt("back")?.workoutType == "stretch")
        #expect(!parser.isParsing)
    }

    @Test("Thinking is left out, and a declined answer isn't shown as advice")
    func newerModels() throws {
        let thinking = #"{"stop_reason":"end_turn","content":[{"type":"thinking","thinking":"","signature":"x"},{"type":"text","text":"Rest today."}]}"#
        #expect(try AssistantReply.text(in: Data(thinking.utf8)) == "Rest today.")
        let declined = #"{"stop_reason":"refusal","content":[{"type":"text","text":"You could"}]}"#
        #expect(try AssistantReply.text(in: Data(declined.utf8)) == nil)
        let cutOff = #"{"stop_reason":"max_tokens","content":[{"type":"thinking","thinking":"","signature":"x"}]}"#
        #expect(try AssistantReply.text(in: Data(cutOff.utf8)) == nil)
    }

    @Test("Malformed replies are refused without a crash",
          arguments: ["", "No workout here", "} backwards {", "{", #"{"title":"#, "[1,2]", #"{"exercises":"none"}"#])
    func malformed(text: String) async {
        let parser = WorkoutParserService(supabase: StubServer().client(), claudeProxy: Proxy(.reply(200, reply(text))).client())
        #expect(await parser.parseLiftTemplatePrompt("push day") == nil)
        #expect(NutritionService.shared.decodeEstimate(from: reply(text)) == nil)
    }
}

// MARK: - Fixture

enum Answer: Sendable {
    case reply(Int, Data)
    case fail(URLError.Code)
}

private final class Proxy: Sendable {
    static let request = ClaudeProxyTextRequest(model: "test", max_tokens: 1, system: "", messages: [])

    private struct State {
        var answer: Answer
        var afterRefresh: Answer?
        var refreshedToken: String? = "a.b.new"
        var requests: [URLRequest] = []
        var refreshes = 0
    }
    private let state: OSAllocatedUnfairLock<State>
    private let delay: Duration

    init(_ answer: Answer, delay: Duration = .zero) {
        state = .init(initialState: State(answer: answer))
        self.delay = delay
    }

    var requests: [URLRequest] { state.withLock { $0.requests } }
    var refreshes: Int { state.withLock { $0.refreshes } }
    func answer(_ answer: Answer) { state.withLock { $0.answer = answer } }
    func answerAfterRefresh(_ answer: Answer) { state.withLock { $0.afterRefresh = answer } }
    func refreshFails() { state.withLock { $0.refreshedToken = nil } }

    func client() -> ClaudeProxyClient {
        ClaudeProxyClient(
            endpointURL: URL(string: "http://atlas.invalid/functions/v1/claude-proxy"), anonKey: "test",
            accessTokenProvider: { "a.b.old" },
            refreshedToken: { [state] in
                state.withLock {
                    $0.refreshes += 1
                    if let next = $0.afterRefresh { $0.answer = next }
                    return $0.refreshedToken
                }
            },
            transport: { [state, delay] request in
                let answer = state.withLock { $0.requests.append(request); return $0.answer }
                try await Task.sleep(for: delay)
                switch answer {
                case .fail(let code): throw URLError(code)
                case .reply(let status, let data):
                    return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
                }
            }
        )
    }
}
