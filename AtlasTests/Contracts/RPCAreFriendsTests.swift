import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-550 friendship check", .localDatabase)
struct RPCAreFriendsTests {
    @Test("It answers only about your own friendships")
    func answers() async throws {
        let circle = try await Circle()
        func ask(_ person: LocalDatabase.Person, _ a: LocalDatabase.Person, _ b: LocalDatabase.Person) async throws -> Bool {
            try await person.client.rpc("are_friends", params: ["uid1": a.id.atlasId, "uid2": b.id.atlasId]).execute().value
        }
        #expect(try await ask(circle.athlete, circle.athlete, circle.friend))
        #expect(try await ask(circle.friend, circle.athlete, circle.friend))
        #expect(try await !ask(circle.athlete, circle.athlete, circle.pendingFriend))
        #expect(try await !ask(circle.stranger, circle.athlete, circle.friend))
        await #expect(throws: PostgrestError.self) {
            let _: Bool = try await circle.anonymous.rpc("are_friends", params: ["uid1": circle.athlete.id.atlasId, "uid2": circle.friend.id.atlasId]).execute().value
        }
    }
}
