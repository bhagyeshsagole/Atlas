import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-447, F-495…F-499 strength goals", .localDatabase)
struct DBPrGoalsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let exercise = try await circle.athlete.client.defaultExercise()
        let row = try await circle.athlete.client.add("pr_goals", ["user_id": circle.athlete.key, "exercise_id": .string(exercise), "target_weight_lb": 225,
                                                                  "starting_weight_lb": 185, "started_at": "2026-12-01"])
        #expect(row["target_reps"] != nil)
        try await Contract(table: "pr_goals", coachReads: true, change: ["target_weight_lb": 235])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("An exercise has one goal, and saving again replaces it")
    func replace() async throws {
        let athlete = try await LocalDatabase.person()
        let exercise = try await athlete.client.defaultExercise()
        for weight in [225, 235] {
            try await athlete.client.from("pr_goals").upsert(["user_id": athlete.key, "exercise_id": .string(exercise), "target_weight_lb": .integer(weight),
                "starting_weight_lb": 185, "started_at": "2026-12-01"], onConflict: "user_id,exercise_id").execute()
        }
        let goals = await athlete.client.visible("pr_goals", ["user_id": athlete.id.atlasId])
        #expect(goals.map { $0["target_weight_lb"]?.intValue } == [235])
    }
}
