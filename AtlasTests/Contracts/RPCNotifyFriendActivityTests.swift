import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-555 friend activity alerts", .localDatabase)
struct RPCNotifyFriendActivityTests {
    @Test("Saving a workout or meal calls the alert service once, only when that kind is shared")
    func webhook() async throws {
        let athlete = try await LocalDatabase.person()
        func sent() async throws -> [Row] {
            var request = URLRequest(url: try #require(URL(string: "http://127.0.0.1:54324/local/webhooks?user=" + athlete.id.atlasId)))
            request.setValue("local-simulator-only", forHTTPHeaderField: "apikey")
            return try JSONDecoder().decode([Row].self, from: await URLSession.shared.data(for: request).0)
        }
        func save() async throws {
            try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "title": "Push", "notes": "Private note", "started_at": "2026-12-01T10:00:00Z"])
            try await athlete.client.add("food_logs", ["user_id": athlete.key, "meal_type": "lunch", "description": "Private meal", "calories": 500])
        }
        try await save()
        #expect(try await sent().isEmpty)
        try await Circle.share(athlete, workouts: true, meals: false, sleep: true)
        try await save()
        let calls = try await sent()
        #expect(calls.compactMap { $0["activityType"]?.stringValue } == ["workout"])
        #expect(calls.first?["summary"]?.objectValue?["title"] == "Push")
        let text = String(decoding: try JSONEncoder().encode(calls), as: UTF8.self)
        #expect(!text.contains("Private"))
    }
}
