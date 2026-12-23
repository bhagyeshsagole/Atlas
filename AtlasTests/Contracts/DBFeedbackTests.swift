import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-441, F-474 feedback", .localDatabase)
struct DBFeedbackTests {
    @Test("Feedback is sent as yourself and read by nobody")
    func access() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        var row: Row = ["user_id": athlete.key, "category": "general", "rating": 4, "message": "Works well", "app_version": "1.0",
                        "build_number": "1", "os_version": "iOS 27", "device_model": "iPhone"]
        try await athlete.client.from("feedback").insert(row).execute()
        #expect(await athlete.client.visible("feedback", [:]).isEmpty)
        await #expect(throws: PostgrestError.self) { try await stranger.client.from("feedback").insert(row).execute() }
        row["message"] = "Hi"
        await #expect(throws: PostgrestError.self) { try await athlete.client.from("feedback").insert(row).execute() }
        await #expect(throws: PostgrestError.self) { try await LocalDatabase.client().from("feedback").insert(row).execute() }
    }
}
