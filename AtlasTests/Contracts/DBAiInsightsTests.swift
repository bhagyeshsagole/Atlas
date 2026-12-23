import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-434, F-462…F-464 saved AI insights", .localDatabase)
struct DBAiInsightsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("ai_insights", ["user_id": circle.athlete.key, "insight_type": "daily_mini", "content": "Rest"])
        try await Contract(table: "ai_insights", canUpdate: false, change: ["content": "Changed"])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("The app saves and reads both kinds, and an exercise is found by its ID")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let saved = SavedInsights(supabase: athlete.client)
        #expect(try await saved.daily(for: athlete.id) == nil)
        try await saved.saveDaily("Rest today", context: .object(["hrv": 71.5]), for: athlete.id)
        #expect(try await saved.daily(for: athlete.id) == "Rest today")
        let tomorrow = Date.now.addingTimeInterval(26 * 60 * 60)
        #expect(try await saved.daily(for: athlete.id, on: tomorrow) == nil)

        let bench = UUID()
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        try await saved.saveAnalysis(.init(content: "Add 5 lb", date: date), of: bench, for: athlete.id)
        ProtectedFileStore.remove(key: SavedInsights.key(for: athlete.id))
        let synced = try await saved.analysis(of: bench, for: athlete.id)
        #expect(synced?.content == "Add 5 lb")
        #expect(abs((synced?.date ?? .distantPast).timeIntervalSince(date)) < 1)
        #expect(try await saved.analysis(of: UUID(), for: athlete.id) == nil)
        await #expect(throws: PostgrestError.self) {
            try await athlete.client.add("ai_insights", ["user_id": athlete.key, "insight_type": "other", "content": "x"])
        }
    }
}
