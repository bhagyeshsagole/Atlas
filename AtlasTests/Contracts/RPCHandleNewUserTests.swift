import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-552 new accounts", .localDatabase)
struct RPCHandleNewUserTests {
    @Test("Signing up creates an account with sharing off")
    func created() async throws {
        let athlete = try await LocalDatabase.person()
        let row = try #require(await athlete.client.visible("users", ["id": athlete.id.atlasId]).first)
        #expect(row["share_workouts"] == false && row["share_meals"] == false && row["share_sleep"] == false && row["sharing_consent_at"] == .null)
        #expect(row["preferred_unit"] == "lb")
        await #expect(throws: PostgrestError.self) { try await athlete.client.rpc("handle_new_user").execute() }
    }
}
