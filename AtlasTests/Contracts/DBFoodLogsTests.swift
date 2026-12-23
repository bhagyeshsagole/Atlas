import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-442, F-475…F-480 meals", .localDatabase)
struct DBFoodLogsTests {
    private func meal(_ athlete: LocalDatabase.Person, _ time: String = "2026-12-01T17:30:00Z") async throws -> Row {
        try await athlete.client.add("food_logs", ["user_id": athlete.key, "meal_type": "lunch", "description": "Dal", "calories": 640,
                                                  "protein_g": 31.5, "saturated_fat_g": 4, "logged_at": .string(time)])
    }

    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await meal(circle.athlete)
        try await Contract(table: "food_logs", friendReads: true, coachReads: true, change: ["calories": 700])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("A friend loses access when either person stops sharing meals")
    func consent() async throws {
        let circle = try await Circle()
        let match = ["id": try #require(try await meal(circle.athlete)["id"]?.stringValue)]
        for person in [circle.athlete, circle.friend] {
            #expect(await circle.friend.client.visible("food_logs", match).count == 1)
            try await Circle.share(person, workouts: true, meals: false, sleep: true)
            #expect(await circle.friend.client.visible("food_logs", match).isEmpty)
            try await Circle.share(person, workouts: true, meals: true, sleep: true)
        }
        #expect(await circle.friend.client.removed("friendships", ["to_user": circle.friend.id.atlasId]) == 1)
        #expect(await circle.friend.client.visible("food_logs", match).isEmpty)
    }

    @Test("The app reads a day's meals, removes a value from one and moves it to another day")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        let row = try await meal(athlete, day.ISO8601Format())
        let service = NutritionService(supabase: athlete.client, health: nil)
        let logs = await service.fetchLogs(for: day, userId: athlete.id)
        #expect(logs.map(\.description) == ["Dal"] && logs.first?.protein_g == 31.5 && logs.first?.saturated_fat_g == 4)
        #expect(abs((logs.first?.loggedAtDate ?? .distantPast).timeIntervalSince(day)) < 1)
        let id = try #require(UUID(uuidString: row["id"]?.stringValue ?? ""))
        try await service.updateMeal(id: id, userId: athlete.id, mealType: "lunch", description: "Dal", calories: 600, proteinG: nil,
                                     carbsG: 80, fatG: nil, fiberG: nil, loggedAt: day)
        let edited = try #require(try await service.logs(on: day, userId: athlete.id).first)
        #expect(edited.calories == 600 && edited.protein_g == nil && edited.saturated_fat_g == nil && edited.carbs_g == 80)
        try await service.updateMeal(id: id, userId: athlete.id, mealType: "lunch", description: "Dal", calories: 600, proteinG: nil,
                                     carbsG: 80, fatG: nil, fiberG: nil, loggedAt: day.addingTimeInterval(-2 * 86_400))
        #expect(try await service.logs(on: day, userId: athlete.id).isEmpty)
        await service.deleteMeal(id: id, userId: athlete.id)
        #expect(await athlete.client.visible("food_logs", ["id": id.atlasId]).isEmpty)
    }
}
