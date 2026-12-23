import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-391 to F-406 answers without a connection")
struct SiriAnswerTests {
    private func offline(_ account: UUID, _ body: (SupabaseClient) async throws -> Void) async throws {
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        for table in ["workouts", "workout_sets", "food_logs", "nutrition_goals", "climbing_logs", "exercises"] {
            server.on("/rest/v1/" + table) { _ in .failure(.notConnectedToInternet) }
        }
        try await body(server.client())
    }

    @Test("A failed read is an error, never \"nothing logged\"")
    func failures() async throws {
        let account = UUID()
        try await offline(account) { client in
            let bench = ExerciseEntity(id: UUID(), name: "Bench", muscleGroup: "Chest", category: "Compound")
            for best in [true, false] {
                await #expect(throws: (any Error).self) {
                    try await ExerciseIntentDataService.load(exercise: bench, userId: account, interval: nil, chooseBest: best, in: client)
                }
            }
            await #expect(throws: (any Error).self) { try await ClimbingIntentDataService.load(interval: nil, userId: account, in: client) }
            await #expect(throws: (any Error).self) { try await LastMealIntent.lastMeal(of: account, in: client) }
            await #expect(throws: (any Error).self) { try await AtlasEntityStore.fetchWorkouts(in: client) }
            await #expect(throws: (any Error).self) { try await WidgetSnapshotBuilder(supabase: client).loadLastWorkout(userId: account) }
        }
    }

    @Test("The default exercises are there before sign-in")
    func signedOut() async throws {
        let server = StubServer(), id = UUID()
        defer { server.close() }
        server.on("/rest/v1/exercises") { _ in
            .json(200, #"[{"id":"\#(id)","name":"Bench Press","muscle_group":"chest","category":"compound","is_default":true}]"#)
        }
        #expect(try await AtlasEntityStore.fetchExercises(in: server.client()).map(\.id) == [id])
        #expect(server.calls(to: "/rest/v1/workout_sets").isEmpty)
    }

    @Test("Today's nutrition offline uses only this account's snapshot from today")
    func nutrition() async throws {
        let account = UUID(), now = Date()
        func snapshot(_ owner: UUID?, _ date: Date) -> WidgetSnapshot {
            let day = NutritionDay(date: date, calories: 900, proteinG: 60, carbsG: 0, fatG: 0, fiberG: 0, calorieGoal: 2_000, proteinGoalG: 150, status: "inProgress")
            return WidgetSnapshot(generatedAt: date, weeklyStreak: 0, last7Days: [], monthDays: [], templates: [],
                                  nutritionToday: day, nutrition7d: [], nutrition30d: [], accountID: owner)
        }
        try await offline(account) { client in
            #expect(await NutritionTodayIntent.today(for: account, now: now, in: client, saved: snapshot(account, now))?.calories == 900)
            for saved in [snapshot(account, now - 86_400), snapshot(UUID(), now), snapshot(nil, now), nil] {
                #expect(await NutritionTodayIntent.today(for: account, now: now, in: client, saved: saved) == nil)
            }
        }
    }

    @Test("The same meal saved again after a lost answer keeps its ID, and a second serving gets a new one")
    func mealRetry() async throws {
        let server = StubServer(), account = UUID()
        defer { server.close() }
        server.signIn(account)
        server.on("/rest/v1/food_logs") { $0.method == "POST" ? .failure(.networkConnectionLost) : .json(200, "[]") }
        let service = NutritionService(supabase: server.client(), health: nil)
        func save(_ text: String) async throws {
            try await service.logMeal(userId: account, mealType: "lunch", description: text, calories: 500, proteinG: 30, carbsG: nil, fatG: nil, fiberG: nil, aiAnalysis: nil)
        }
        await #expect(throws: (any Error).self) { try await save("Rice") }
        server.on("/rest/v1/food_logs") { $0.method == "POST" ? .json(201, "") : .json(200, "[]") }
        try await save("Rice")
        try await save("Rice")
        let ids = server.calls(to: "/rest/v1/food_logs").filter { $0.method == "POST" }.compactMap { $0.rows.first?["id"] as? String }
        #expect(ids.count == 3 && ids[0] == ids[1] && ids[1] != ids[2])
    }

    @Test("Paging stops at a short page and counts a row that moved once")
    func pages() async throws {
        struct Row: Identifiable { let id: Int }
        let server = [Row(id: 1), Row(id: 2), Row(id: 2), Row(id: 3), Row(id: 4)]
        var asked: [[Int]] = []
        let rows = try await Pages.all(of: 2) { first, last in
            asked.append([first, last])
            return Array(server[min(first, 5)..<min(last + 1, 5)])
        }
        #expect(rows.map(\.id) == [1, 2, 3, 4] && asked == [[0, 1], [2, 3], [4, 5]])
        #expect(try await Pages.all(of: 2, upTo: 3) { Array(server[$0...$1]) }.count == 2)
    }
}
