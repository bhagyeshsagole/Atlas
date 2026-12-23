import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-435, F-465 climbs", .localDatabase)
struct DBClimbingLogsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let workout = try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "climb", "started_at": "2026-12-01T10:00:00Z"])
        let row = try await circle.athlete.client.add("climbing_logs", [
            "user_id": circle.athlete.key, "workout_id": workout["id"]!, "grade_system": "v_scale", "grade": "V5", "result": "send"])
        try await Contract(table: "climbing_logs", change: ["attempts": 4]).check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("A finished session saves one workout and every climb")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let logger = ClimbingLoggerService(startedAt: .now - 3600, supabase: athlete.client)
        logger.logClimb(grade: "V4", color: "Blue", attempts: 1, result: .flash)
        logger.logClimb(grade: "V6", attempts: 5, result: .project)
        let id = try await logger.saveSession(userId: athlete.id)
        #expect(await athlete.client.visible("workouts", ["id": id.atlasId]).first?["workout_type"] == "climb")
        let climbs = await athlete.client.visible("climbing_logs", ["workout_id": id.atlasId])
        #expect(Set(climbs.compactMap { $0["result"]?.stringValue }) == ["flash", "project"])
        #expect(climbs.allSatisfy { $0["user_id"] == athlete.key })
    }

    @Test("Saving again after a lost answer leaves one session with the current climbs")
    func retry() async throws {
        let athlete = try await LocalDatabase.person()
        let logger = ClimbingLoggerService(startedAt: .now - 3600, supabase: athlete.client)
        logger.logClimb(grade: "V4", attempts: 1, result: .flash)
        logger.logClimb(grade: "V5", attempts: 2, result: .send)
        _ = try await logger.saveSession(userId: athlete.id)
        logger.deleteClimb(id: try #require(logger.climbs.first?.id))
        let id = try await logger.saveSession(userId: athlete.id)
        #expect(id == logger.workoutId)
        #expect(await athlete.client.visible("workouts", ["user_id": athlete.id.atlasId]).count == 1)
        #expect(await athlete.client.visible("climbing_logs", ["workout_id": id.atlasId]).map { $0["grade"] } == ["V5"])
    }
}
