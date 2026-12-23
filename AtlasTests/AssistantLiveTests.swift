import Foundation
import Testing
@testable import Atlas

private let environment = ProcessInfo.processInfo.environment

/// Sends Atlas's real prompts to the real models and reads the answers with the app's own code. It costs a few cents, so it runs only with a key:
/// `TEST_RUNNER_ATLAS_AI_KEY=… tools/astra/verify test AtlasTests/AssistantLiveTests`. A photo of a meal is optional, as a path in `TEST_RUNNER_ATLAS_AI_PHOTO`.
@MainActor
@Suite(.enabled(if: environment["ATLAS_AI_KEY"] != nil), .serialized)
struct AssistantLiveTests {
    /// The body is what the app sends. Only the address and the key differ from the Edge Function.
    private let anthropic = ClaudeProxyClient(endpointURL: URL(string: "https://api.anthropic.com/v1/messages"), anonKey: "", accessTokenProvider: { nil }, transport: { request in
        var request = request
        request.setValue(nil, forHTTPHeaderField: "apikey")
        request.setValue(environment["ATLAS_AI_KEY"], forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let started = Date.now
        let (data, response) = try await URLSession.shared.data(for: request)
        let reply = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        print("AI", reply?["model"] ?? "-", reply?["stop_reason"] ?? "-", (reply?["usage"] as? [String: Any])?["output_tokens"] ?? "-", "tokens", String(format: "%.1f s", Date.now.timeIntervalSince(started)))
        #expect((response as? HTTPURLResponse)?.statusCode == 200, "\(String(decoding: data.prefix(300), as: UTF8.self))")
        return (data, response)
    })

    @Test(arguments: ["2 large eggs and 2 slices of toast with butter", "big bowl of chicken biryani, small raita", "chipotle bowl double chicken no rice"])
    func meals(text: String) async throws {
        let server = StubServer()
        defer { server.close() }
        let estimate = try #require(await NutritionService(supabase: server.client(), health: nil, claudeProxy: anthropic).estimateNutrition(description: text))
        print(text, estimate)
        #expect(estimate.items.count >= 2 || text.hasPrefix("chipotle"))
        // Protein and carbohydrate have 4 kcal in a gram, fat has 9. A sound estimate is close to that.
        let sum = estimate.items.reduce(0.0) { $0 + Double($1.calories) }
        let macros = estimate.items.reduce(0.0) { $0 + 4 * $1.protein_g + 4 * $1.carbs_g + 9 * $1.fat_g }
        #expect(sum > 150 && abs(sum - macros) < 0.25 * sum)
    }

    @Test func mealPhoto() async throws {
        guard let path = environment["ATLAS_AI_PHOTO"] else { return print("No photo given, so the photo prompt wasn't tried.") }
        let server = StubServer(), photo = try Data(contentsOf: URL(filePath: path))
        defer { server.close() }
        let estimate = try #require(await NutritionService(supabase: server.client(), health: nil, claudeProxy: anthropic).estimateNutrition(imageData: photo, details: ""))
        print(estimate)
        #expect(!estimate.items.isEmpty)
    }

    @Test func workouts() async throws {
        let server = StubServer()
        defer { server.close() }
        let parser = WorkoutParserService(supabase: server.client(), claudeProxy: anthropic)
        let pasted = try #require(await parser.parseWorkoutText("Pull day\nPull-ups\nS1: BW x 10\nS2: BW x 8\nBarbell row\nS1: 60kg × 8\nS2: 62.5 kg × 8\nS3: 62.5kg x 7"))
        #expect(pasted.exercises.map(\.sets.count) == [2, 3])
        #expect(pasted.exercises[1].sets.map(\.weightKg) == [60, 62.5, 62.5] && pasted.exercises[1].sets.map(\.reps) == [8, 8, 7])
        #expect(pasted.exercises[0].sets.allSatisfy { $0.isBodyweight == true })

        let exact = try #require(await parser.parseLiftTemplatePrompt("only bench press 5x5 and dips 3x10, no extras"))
        #expect(exact.exercises.map(\.sets.count) == [5, 3])
        let vague = try #require(await parser.parseLiftTemplatePrompt("leg day"))
        #expect((3...8).contains(vague.exercises.count))
        let stretch = try #require(await parser.parseStretchTemplatePrompt("hips after a long run"))
        #expect((5...8).contains(stretch.exercises.count) && stretch.exercises.allSatisfy { $0.sets.allSatisfy { ($0.holdDurationSeconds ?? 0) > 0 } })
    }

    @Test func advice() async throws {
        let server = StubServer(), account = UUID()
        defer { server.close(); ProtectedFileStore.remove(key: SavedInsights.key(for: account)) }
        server.on("/ai_insights") { $0.method == "GET" ? .json(200, "[]") : .json(201, "") }
        let service = AIService(supabase: server.client(), claudeProxy: anthropic)
        let sessions = (0..<4).map { (date: Date.now.addingTimeInterval(Double($0 - 4) * 4 * 86_400), sets: [(weightLb: 185.0, reps: 5), (weightLb: 185.0, reps: 4)]) }
        let analysis = try #require(await service.exerciseAnalysis(userId: account, exerciseId: UUID(), exerciseName: "Bench Press", sessions: sessions, lastSetDate: .now))
        let context = InsightContext(readinessScore: "green", rhr: 52, hrv: 71.5, sleepHours: nil, steps: 8_000, todayWorkouts: [], weeklyLifts: 3, weeklyRuns: 1, todayFoodLogs: [], nutritionGoals: nil)
        let day = try #require(await service.dailyMiniInsight(userId: account, context: context, forceRefresh: true))
        let longer = try await service.analysis("I ran 20, 24 and 31 miles in the last three weeks. My longest run is 9 miles. What should next week look like?")
        for text in [analysis, day, longer] {
            print(text, "\n")
            #expect(!text.contains("**") && !text.contains("#") && text.last?.isPunctuation == true)
        }
        #expect(analysis.contains("185"))
    }
}
