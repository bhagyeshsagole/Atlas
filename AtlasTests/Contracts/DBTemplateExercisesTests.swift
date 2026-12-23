import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-453, F-516…F-519 exercises in a routine", .localDatabase)
struct DBTemplateExercisesTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let template = try await circle.athlete.client.add("workout_templates", ["user_id": circle.athlete.key, "name": "Push", "workout_type": "lift"])
        let exercise = try await circle.athlete.client.defaultExercise()
        let row = try await circle.athlete.client.add("template_exercises", ["template_id": template["id"]!, "exercise_id": .string(exercise), "display_order": 0])
        try await Contract(table: "template_exercises", owner: "template_id", change: ["default_sets": 5])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }
}
