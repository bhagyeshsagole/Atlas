import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-443, F-481 alerts for each friend", .localDatabase)
struct DBFriendNotificationPreferencesTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("friend_notification_preferences", ["user_id": circle.athlete.key, "friend_id": circle.friend.key, "muted": false])
        #expect(row["workout_notifications"] == true && row["meal_notifications"] == true)
        try await Contract(table: "friend_notification_preferences", change: ["muted": true])
            .check(circle, row: row, match: ["user_id": circle.athlete.id.atlasId, "friend_id": circle.friend.id.atlasId])
    }
}
