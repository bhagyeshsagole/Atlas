import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-446, F-491…F-494 nutrition targets", .localDatabase)
struct DBNutritionGoalsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("nutrition_goals", ["user_id": circle.athlete.key, "daily_calorie_target": 2400])
        try await Contract(table: "nutrition_goals", change: ["daily_protein_target_g": 170])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }
}
