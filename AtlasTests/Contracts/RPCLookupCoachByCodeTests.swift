import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-553 coach codes", .localDatabase)
struct RPCLookupCoachByCodeTests {
    @Test("A code gives a coach's name, never their email, and only to signed-in people")
    func lookup() async throws {
        let coach = try await LocalDatabase.person(), athlete = try await LocalDatabase.person()
        let profile = try await coach.client.add("profiles", ["id": coach.key, "email": "coach@atlas.invalid", "full_name": "Sam", "role": "coach"])
        let code = try #require(profile["coach_code"]?.intValue)
        #expect((100_000...999_999).contains(code))
        let rows: [Row] = try await athlete.client.rpc("lookup_coach_by_code", params: ["p_coach_code": code]).execute().value
        #expect(rows == [["id": coach.key, "full_name": "Sam"]])
        let none: [Row] = try await athlete.client.rpc("lookup_coach_by_code", params: ["p_coach_code": 1]).execute().value
        #expect(none.isEmpty)
        await #expect(throws: PostgrestError.self) {
            let _: [Row] = try await LocalDatabase.client().rpc("lookup_coach_by_code", params: ["p_coach_code": code]).execute().value
        }
    }
}
