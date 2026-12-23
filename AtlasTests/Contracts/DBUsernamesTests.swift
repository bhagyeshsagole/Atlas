import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-456, F-522…F-524 usernames", .localDatabase)
struct DBUsernamesTests {
    @Test("Signed-in people can find a username, and only its owner can set it")
    func access() async throws {
        let athlete = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        let name = "n" + String(athlete.id.atlasId.replacingOccurrences(of: "-", with: "").prefix(14))
        try await athlete.client.add("usernames", ["user_id": athlete.key, "username": .string(name)])
        #expect(await stranger.client.visible("usernames", ["username": name]).count == 1)
        #expect(await LocalDatabase.client().visible("usernames", ["username": name]).isEmpty)
        #expect(await stranger.client.changed("usernames", ["username": name], set: ["username": "taken_over"]) == 0)
        await #expect(throws: PostgrestError.self) { try await stranger.client.add("usernames", ["user_id": stranger.key, "username": .string(name)]) }
        for bad in ["ab", "Has Space", "UPPER", String(repeating: "a", count: 21)] {
            await #expect(throws: PostgrestError.self) { try await stranger.client.add("usernames", ["user_id": stranger.key, "username": .string(bad)]) }
        }
        await #expect(throws: SocialService.UsernameError.self) { try await SocialService(db: stranger.client).setUsername(name, userId: stranger.id.atlasId) }
        #expect(await athlete.client.changed("usernames", ["username": name], set: ["username": .string(name + "x")]) == 1)
    }
}
