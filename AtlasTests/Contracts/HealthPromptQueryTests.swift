import Foundation
import Supabase
import Testing
@testable import Atlas

@Suite("F-339 saved workouts at the same time", .localDatabase)
struct HealthPromptQueryTests {
    @Test("Only this account's workouts count, including a long one that started earlier")
    func overlap() async throws {
        let circle = try await Circle()
        let start = try Date("2026-12-22T10:00:00Z", strategy: .iso8601)
        let run = DateInterval(start: start, duration: 1800)
        func isLogged() async throws -> Bool {
            try await HealthPrompt.isLogged(run, by: circle.athlete.id, in: circle.athlete.client)
        }
        // A friend trained at the same time, and the athlete can see it.
        try await circle.friend.client.add("workouts", ["user_id": circle.friend.key, "workout_type": "run", "started_at": "2026-12-22T10:00:00Z"])
        #expect(try await !isLogged())

        let early = try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "lift",
                                                                     "started_at": "2026-12-22T08:00:00Z", "ended_at": "2026-12-22T09:00:00.5Z"])
        #expect(try await !isLogged())
        try await circle.athlete.client.from("workouts").update(["ended_at": "2026-12-22T09:50:00.5Z"])
            .eq("id", value: try #require(early["id"]?.stringValue)).execute()
        #expect(try await isLogged())
    }

    @Test("An unknown answer throws, so no prompt is sent")
    func unknown() async {
        await #expect(throws: (any Error).self) {
            _ = try await HealthPrompt.isLogged(DateInterval(start: .now, duration: 60), by: UUID(), in: LocalDatabase.client())
        }
    }
}
