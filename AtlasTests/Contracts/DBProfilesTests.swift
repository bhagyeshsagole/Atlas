import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-448, F-500 shared profiles", .localDatabase)
struct DBProfilesTests {
    @Test("A profile is visible to its owner and to coaches the athlete has asked, never to friends or strangers")
    func access() async throws {
        let circle = try await Circle()
        let match = ["id": circle.athlete.id.atlasId]
        for person in [circle.athlete, circle.coach, circle.pendingCoach] {
            #expect(await person.client.visible("profiles", match).count == 1)
        }
        for person in [circle.friend, circle.privateFriend, circle.stranger] {
            #expect(await person.client.visible("profiles", match).isEmpty)
        }
        #expect(await circle.anonymous.visible("profiles", match).isEmpty)
        for person in [circle.coach, circle.friend, circle.stranger] {
            #expect(await person.client.changed("profiles", match, set: ["full_name": "Changed"]) == 0)
            #expect(await person.client.removed("profiles", match) == 0)
        }
        await #expect(throws: PostgrestError.self) {
            try await circle.stranger.client.add("profiles", ["id": circle.friend.key, "email": "x@atlas.invalid"])
        }
        #expect(await circle.athlete.client.changed("profiles", match, set: ["notify_friend_meals": false]) == 1)
        #expect(await circle.athlete.client.visible("profiles", ["id": circle.coach.id.atlasId]).count == 1)
        #expect(await circle.athlete.client.visible("profiles", ["id": circle.stranger.id.atlasId]).isEmpty)
    }
}
