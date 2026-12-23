import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-445, F-486…F-490 daily health", .localDatabase)
struct DBHealthMetricsTests {
    private struct Access: Encodable {
        let viewer: UUID
        var as_role = "coach", metrics = ["sleep_summary", "recovery_summary"]
    }

    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("health_metrics", ["user_id": circle.athlete.key, "date": "2026-12-01", "sleep_hours": 7.5, "readiness_score": "green"])
        // Being someone's coach opens training and meals. Health needs its own yes from the athlete.
        #expect(await circle.coach.client.visible("health_metrics", [:]).isEmpty)
        try await circle.athlete.client.rpc("set_access", params: Access(viewer: circle.coach.id)).execute()
        try await Contract(table: "health_metrics", coachReads: true, change: ["sleep_hours": 8])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("Each day has one row, and every readiness state the app has can be stored")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        for state in HealthMetrics.ReadinessScore.allCases {
            try await athlete.client.from("health_metrics").upsert([
                "user_id": athlete.key, "date": "2026-12-02", "hrv_ms": 71.5, "readiness_score": .string(state.stored)
            ], onConflict: "user_id,date").execute()
        }
        let rows: [HealthMetricsRow] = try await athlete.client.from("health_metrics")
            .select("id, user_id, date, resting_heart_rate, hrv_ms, sleep_hours, sleep_quality, readiness_score, steps").execute().value
        #expect(rows.count == 1 && rows.first?.hrv_ms == 71.5)
    }
}
