import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-457, F-525…F-529 accounts", .localDatabase)
struct DBUsersTests {
    @Test("Height, weight and sharing choices stay with the athlete, even from friends and coaches")
    func access() async throws {
        let circle = try await Circle()
        let match = ["id": circle.athlete.id.atlasId]
        #expect(await circle.athlete.client.visible("users", match).count == 1)
        for person in [circle.friend, circle.privateFriend, circle.pendingFriend, circle.coach, circle.stranger] {
            #expect(await person.client.visible("users", match).isEmpty)
            #expect(await person.client.changed("users", match, set: ["share_meals": true]) == 0)
            #expect(await person.client.removed("users", match) == 0)
        }
        #expect(await circle.anonymous.visible("users", match).isEmpty)
    }

    @Test("The app loads, saves and shares only its own account")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let service = ProfileService(supabase: athlete.client)
        try await service.save(userId: athlete.id, displayName: "Asha", heightCm: 170, weightKg: 62.5, preferredUnit: "kg", preferredDistanceUnit: "mi")
        #expect(service.profile?.display_name == "Asha" && service.profile?.weight_kg == 62.5 && service.profile?.preferred_distance_unit == "mi")
        #expect(service.profile?.share_meals == false && service.profile?.sharing_consent_at == nil)
        try await service.setSharing(userId: athlete.id, shareWorkouts: true, shareMeals: false, shareSleep: true)
        let row = try #require(await athlete.client.visible("users", ["id": athlete.id.atlasId]).first)
        #expect(row["share_workouts"] == true && row["share_meals"] == false && row["share_sleep"] == true && row["sharing_consent_at"] != .null)
        await #expect(throws: (any Error).self) {
            try await service.save(userId: UUID(), displayName: "Other", heightCm: nil, weightKg: nil, preferredUnit: "lb")
        }
    }
}
