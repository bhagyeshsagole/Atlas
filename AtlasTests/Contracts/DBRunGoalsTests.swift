import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-450, F-507…F-511 run goals", .localDatabase)
struct DBRunGoalsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("run_goals", ["user_id": circle.athlete.key, "goal_type": "distance", "target_distance_km": 21.1])
        try await Contract(table: "run_goals", coachReads: true, change: ["target_distance_km": 42.2])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("A goal needs the target for its own type")
    func targets() async throws {
        let athlete = try await LocalDatabase.person()
        for row: Row in [["goal_type": "distance"], ["goal_type": "duration", "target_duration_seconds": 0], ["goal_type": "pace", "target_pace_sec_per_km": 300],
                         ["goal_type": "mileage", "target_distance_km": 10]] {
            await #expect(throws: PostgrestError.self) { try await athlete.client.add("run_goals", row.merging(["user_id": athlete.key]) { $1 }) }
        }
        try await athlete.client.add("run_goals", ["user_id": athlete.key, "goal_type": "pace", "target_pace_sec_per_km": 300,
                                                  "pace_basis": "distance", "pace_basis_value": 5])
    }
}
