import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-459, F-533…F-538 sets", .localDatabase)
struct DBWorkoutSetsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let workout = try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        let exercise = try await circle.athlete.client.defaultExercise()
        let row = try await circle.athlete.client.add("workout_sets", ["workout_id": workout["id"]!, "exercise_id": .string(exercise), "set_number": 1, "weight_lb": 185, "reps": 5])
        try await Contract(table: "workout_sets", owner: "workout_id", friendReads: true, coachReads: true, change: ["reps": 6])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
        await #expect(throws: PostgrestError.self) {
            try await circle.athlete.client.add("workout_sets", ["workout_id": workout["id"]!, "exercise_id": .string(exercise), "set_number": 2, "rpe": 11])
        }
    }
}
