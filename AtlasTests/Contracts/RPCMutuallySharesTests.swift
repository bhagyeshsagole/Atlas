import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-554 mutual consent", .localDatabase)
struct RPCMutuallySharesTests {
    @Test("Both people must share the same thing, and no answer counts as no", arguments: ["workouts", "meals", "sleep"])
    func consent(kind: String) async throws {
        let circle = try await Circle()
        func shares(_ kind: String) async throws -> Bool {
            try await circle.friend.client.rpc("mutually_shares", params: ["target": circle.athlete.id.atlasId, "category": kind]).execute().value
        }
        #expect(try await shares(kind))
        for person in [circle.athlete, circle.friend] {
            try await Circle.share(person, workouts: kind != "workouts", meals: kind != "meals", sleep: kind != "sleep")
            #expect(try await !shares(kind))
            try await Circle.share(person, workouts: true, meals: true, sleep: true)
        }
        #expect(try await !shares("weight"))
    }
}
