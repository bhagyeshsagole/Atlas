import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-556 change times", .localDatabase)
struct RPCSetUpdatedAtTests {
    @Test("Editing a row moves its change time and not its creation time")
    func updated() async throws {
        let athlete = try await LocalDatabase.person()
        let row = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        let match = ["id": try #require(row["id"]?.stringValue)]
        #expect(await athlete.client.changed("workouts", match, set: ["title": "Push", "updated_at": "2020-01-01T00:00:00Z"]) == 1)
        let after = try #require(await athlete.client.visible("workouts", match).first)
        #expect(after["created_at"] == row["created_at"])
        #expect((after["updated_at"]?.stringValue ?? "") > (row["updated_at"]?.stringValue ?? "~"))
    }
}
