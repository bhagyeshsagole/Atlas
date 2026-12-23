import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-438, F-466 error reports", .localDatabase)
struct DBErrorEventsTests {
    @Test("A report can be written for yourself and read by nobody")
    func access() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        let event = DiagnosticEvent(URLError(.timedOut), context: .init(feature: "workout", operation: "save", tags: ["kind": "lift"], fingerprint: ["a"]),
                                    account: athlete.id)
        try await athlete.client.from("error_events").insert(event).execute()
        #expect(await athlete.client.visible("error_events", [:]).isEmpty)
        var row = try JSONDecoder().decode(Row.self, from: JSONEncoder().encode(event))
        row["user_id"] = athlete.key
        await #expect(throws: PostgrestError.self) { try await stranger.client.from("error_events").insert(row).execute() }
        await #expect(throws: PostgrestError.self) { try await LocalDatabase.client().from("error_events").insert(event).execute() }
    }
}
