import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-551 friends widget", .localDatabase)
struct RPCFriendSocialWidgetFeedTests {
    @Test("It returns only what both people share, and stops when consent does")
    func feed() async throws {
        let circle = try await Circle()
        let athlete = circle.athlete
        let today = HealthMetricsRow.dateString(from: .now)
        try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "title": "Push", "started_at": .string(Date.now.ISO8601Format())])
        try await athlete.client.add("food_logs", ["user_id": athlete.key, "meal_type": "lunch", "description": "Dal", "calories": 500, "logged_at": .string(Date.now.ISO8601Format())])
        try await athlete.client.add("health_metrics", ["user_id": athlete.key, "date": .string(today), "sleep_hours": 7.5, "hrv_ms": 71, "readiness_score": "green"])
        func kinds(_ person: LocalDatabase.Person) async throws -> Set<String> {
            let rows: [Row] = try await person.client.rpc("friend_social_widget_feed", params: ["limit_count": 12]).execute().value
            #expect(!rows.contains { $0.values.contains(71) }, "heart data is never in the feed")
            return Set(rows.compactMap { $0["activity_kind"]?.stringValue })
        }
        #expect(try await kinds(circle.friend) == ["workout", "meal", "sleep"])
        for person in [circle.privateFriend, circle.pendingFriend, circle.stranger, circle.coach] { #expect(try await kinds(person).isEmpty) }
        try await Circle.share(athlete, workouts: true, meals: false, sleep: false)
        #expect(try await kinds(circle.friend) == ["workout"])
        await #expect(throws: PostgrestError.self) { let _: [Row] = try await circle.anonymous.rpc("friend_social_widget_feed", params: ["limit_count": 12]).execute().value }
    }
}
