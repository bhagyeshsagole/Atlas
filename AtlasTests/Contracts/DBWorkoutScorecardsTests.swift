import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-458, F-531…F-532 scorecards", .localDatabase)
struct DBWorkoutScorecardsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let workout = try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        let row = try await circle.athlete.client.add("workout_scorecards", ["user_id": circle.athlete.key, "workout_id": workout["id"]!, "overall_score": 8.2])
        try await Contract(table: "workout_scorecards", coachReads: true, change: ["overall_score": 9])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }
}
