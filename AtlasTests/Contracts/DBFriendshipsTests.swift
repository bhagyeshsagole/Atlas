import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-444, F-482…F-485 friend requests", .localDatabase)
struct DBFriendshipsTests {
    @Test("A request starts as pending and only its recipient can answer it")
    func answering() async throws {
        let a = try await LocalDatabase.person(), b = try await LocalDatabase.person(), stranger = try await LocalDatabase.person()
        for status in ["accepted", "declined"] {
            await #expect(throws: PostgrestError.self) {
                try await a.client.add("friendships", ["from_user": a.key, "to_user": b.key, "status": .string(status)])
            }
        }
        await #expect(throws: PostgrestError.self) { try await stranger.client.add("friendships", ["from_user": a.key, "to_user": b.key]) }
        await #expect(throws: PostgrestError.self) { try await a.client.add("friendships", ["from_user": a.key, "to_user": a.key]) }
        let match = ["id": try #require(try await a.client.add("friendships", ["from_user": a.key, "to_user": b.key])["id"]?.stringValue)]
        #expect(await a.client.changed("friendships", match, set: ["status": "accepted"]) == 0)
        #expect(await stranger.client.changed("friendships", match, set: ["status": "accepted"]) == 0)
        #expect(await b.client.changed("friendships", match, set: ["from_user": stranger.key]) == 0)
        #expect(await b.client.changed("friendships", match, set: ["status": "accepted", "from_user": stranger.key]) == 0)
        #expect(await stranger.client.visible("friendships", match).isEmpty)
        #expect(await LocalDatabase.client().visible("friendships", match).isEmpty)
        #expect(await b.client.changed("friendships", match, set: ["status": "accepted"]) == 1)
        #expect(await b.client.changed("friendships", match, set: ["status": "declined"]) == 0)
        #expect(await stranger.client.removed("friendships", match) == 0)
        #expect(await a.client.removed("friendships", match) == 1)
    }

    @Test("The app sends, shows, answers, removes and repeats a request, with names but no email addresses")
    func app() async throws {
        let a = try await LocalDatabase.person(), b = try await LocalDatabase.person()
        let mine = SocialService(db: a.client), theirs = SocialService(db: b.client)
        let aID = a.id.atlasId, bID = b.id.atlasId
        try await a.client.from("users").update(["display_name": "Asha"]).eq("id", value: aID).execute()
        try await b.client.from("users").update(["display_name": "b@example.com"]).eq("id", value: bID).execute()
        let name = "u" + String(b.id.atlasId.replacingOccurrences(of: "-", with: "").prefix(12))
        try await theirs.setUsername(name, userId: bID)
        let found = try #require(try await mine.searchUser(username: name.uppercased()))
        #expect(found.id.lowercased() == bID && found.display_name == nil && found.email == nil)

        for _ in 0..<2 {
            try await mine.sendFriendRequest(to: bID, fromUserId: aID)
            #expect(mine.outgoingRequests.count == 1 && mine.friends.isEmpty)
            await theirs.fetchFriendships(userId: bID)
            let request = try #require(theirs.incomingRequests.first)
            #expect(request.profile?.display_name == "Asha")
            try await theirs.respondToRequest(friendshipId: request.id, accept: true, userId: bID)
            #expect(theirs.friends.count == 1 && theirs.incomingRequests.isEmpty)
            await mine.fetchFriendships(userId: aID)
            #expect(mine.friends.first?.profile?.username == name)
            #expect(mine.friends.first?.profile?.display_name == nil, "an email address is not a name")
            try await mine.removeFriend(friendshipId: request.id, userId: aID)
            #expect(mine.friends.isEmpty)
        }
    }

    @Test("A friend's screen shows what both share, and tells that apart from nothing logged")
    func detail() async throws {
        let circle = try await Circle(), athlete = circle.athlete
        let workout = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "title": "Pull", "started_at": .string(Date.now.formatted(.iso8601))])
        let id = try #require(workout["id"]?.stringValue.flatMap(UUID.init(uuidString:)))
        let own = try await athlete.client.add("exercises", ["name": "Garage Row", "muscle_group": "back", "category": "compound", "is_default": false, "created_by": athlete.key])
        for (number, exercise) in [try #require(own["id"]), .string(try await athlete.client.defaultExercise())].enumerated() {
            try await athlete.client.add("workout_sets", ["workout_id": .string(id.atlasId), "exercise_id": exercise, "set_number": 1, "reps": .integer(5 + number)])
        }
        let detail = FriendDetail(friend: athlete.id.atlasId, client: circle.friend.client)
        #expect(try await detail.sharing() == .init(workouts: true, meals: true, sleep: true))
        #expect(try await detail.workouts().map(\.title) == ["Pull"])
        #expect(try await detail.meals().isEmpty)
        #expect(try await detail.sleep().isEmpty)
        let shown = try #require(try await detail.workout(id))
        #expect(shown.exercises.map { $0.sets.first?.reps } == [5, 6] && shown.exercises[0].name == "Exercise")

        try await Circle.share(circle.friend, workouts: false, meals: true, sleep: true)
        #expect(try await detail.sharing() == .init(workouts: false, meals: true, sleep: true))
        #expect(try await detail.workouts().isEmpty)

        for (day, hours) in [("2026-12-01", AnyJSON.double(7.5)), ("2026-12-02", .null), ("2026-12-03", 8)] {
            try await athlete.client.add("health_metrics", ["user_id": athlete.key, "date": .string(day), "sleep_hours": hours, "hrv_ms": 71,
                                                            "resting_heart_rate": 52, "readiness_score": "green"])
        }
        let nights = try await detail.sleep()
        #expect(nights.map(\.date) == ["2026-12-03", "2026-12-01"] && nights.map(\.sleep_hours) == [8, 7.5])
        #expect(nights.allSatisfy { $0.hrv_ms == nil && $0.resting_heart_rate == nil })
        for person in [circle.privateFriend, circle.pendingFriend, circle.stranger, circle.coach] {
            #expect(try await FriendDetail(friend: athlete.id.atlasId, client: person.client).sleep().isEmpty)
        }
        await #expect(throws: PostgrestError.self) { try await FriendDetail(friend: athlete.id.atlasId, client: circle.anonymous).sleep() }
        try await Circle.share(athlete, workouts: true, meals: true, sleep: false)
        #expect(try await detail.sleep().isEmpty)
        let activity = await SocialService(db: circle.friend.client).fetchLastActivity(friendId: athlete.id.atlasId)
        #expect(activity.workout == nil && activity.meal == nil)
    }
}
