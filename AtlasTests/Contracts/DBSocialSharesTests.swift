import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-452, F-513…F-515 shares", .localDatabase)
struct DBSocialSharesTests {
    @Test("Friends and active coaches can send, and only the recipient can answer")
    func access() async throws {
        let circle = try await Circle()
        func send(_ sender: LocalDatabase.Person, extra: Row = [:]) async -> Row? {
            try? await sender.client.add("social_shares", ["from_user_id": sender.key, "to_user_id": circle.athlete.key, "share_type": "template",
                                                          "payload": ["name": "Pull"]].merging(extra) { $1 })
        }
        for person in [circle.stranger, circle.pendingFriend, circle.pendingCoach, circle.formerCoach] { #expect(await send(person) == nil) }
        #expect(await send(circle.friend, extra: ["status": "accepted"]) == nil)
        #expect(await send(circle.stranger, extra: ["from_user_id": circle.friend.key]) == nil)
        #expect(await send(circle.privateFriend) != nil)
        #expect(await send(circle.coach) != nil)
        let match = ["id": try #require(await send(circle.friend)?["id"]?.stringValue)]
        for person in [circle.stranger, circle.coach] { #expect(await person.client.visible("social_shares", match).isEmpty) }
        #expect(await circle.friend.client.changed("social_shares", match, set: ["status": "accepted"]) == 0)
        #expect(await circle.athlete.client.changed("social_shares", match, set: ["payload": ["name": "Changed"]]) == 0)
        #expect(await circle.athlete.client.changed("social_shares", match, set: ["status": "accepted", "responded_at": "2026-12-01T10:00:00Z"]) == 1)
        #expect(await circle.athlete.client.changed("social_shares", match, set: ["status": "declined"]) == 0)
        #expect(await circle.anonymous.visible("social_shares", match).isEmpty)
    }

    @Test("The app delivers a routine, a meal and a run that has no exercises, and each is answered once")
    func app() async throws {
        let circle = try await Circle()
        let sender = SocialService(db: circle.friend.client), service = SocialService(db: circle.athlete.client)
        let me = circle.friend.id.atlasId, them = circle.athlete.id.atlasId
        let payloads: [(SharePayload, SocialShare.ShareType)] = [
            (.workout(.init(title: "Easy run", workout_type: "run", started_at: "2026-12-01T10:00:00Z", duration_seconds: 1800, exercises: [])), .workout),
            (.template(.init(name: "Pull", workout_type: "lift", exercises: [.init(exercise_name: "Row", muscle_group: "back", category: nil, default_sets: 3)])), .template),
            (.nutrition(.init(description: "Dal", meal_type: "lunch", date: "2026-12-01", calories: 500, protein_g: 30.5, carbs_g: nil, fat_g: nil, fiber_g: nil)), .nutrition)
        ]
        for (payload, type) in payloads {
            try await sender.sendShare(toUserId: them, fromUserId: me, payload: payload, shareType: type, message: "Try this")
        }
        await service.fetchPendingShares(userId: them)
        #expect(Set(service.pendingShares.map(\.share_type)) == [.workout, .template, .nutrition])
        for (payload, type) in payloads {
            #expect(service.pendingShares.first { $0.share_type == type }?.payload == payload)
        }
        for share in service.pendingShares { try await service.respondToShare(shareId: share.id, accept: share.share_type == .workout, userId: them) }
        await service.fetchPendingShares(userId: them)
        #expect(service.pendingShares.isEmpty)
        #expect(await circle.friend.client.visible("social_shares", ["from_user_id": me, "status": "accepted"]).count == 1)
    }
}
