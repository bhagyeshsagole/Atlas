import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-436 coaching", .localDatabase)
struct DBCoachAthleteRelationshipsTests {
    @Test("Nobody can make themselves someone's coach")
    func selfAppointed() async throws {
        let circle = try await Circle()
        try await circle.athlete.client.add("workouts", ["user_id": circle.athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        try await circle.stranger.client.add("profiles", ["id": circle.stranger.key, "email": "stranger@atlas.invalid", "role": "coach"])
        for status in ["active", "pending", "paused"] {
            await #expect(throws: PostgrestError.self) {
                try await circle.stranger.client.add("coach_athlete_relationships",
                    ["coach_id": circle.stranger.key, "athlete_id": circle.athlete.key, "status": .string(status)])
            }
        }
        #expect(await circle.stranger.client.visible("workouts", ["user_id": circle.athlete.id.atlasId]).isEmpty)
        // An athlete can't skip the coach's approval either.
        try await circle.friend.client.add("profiles", ["id": circle.friend.key, "email": "friend@atlas.invalid"])
        await #expect(throws: PostgrestError.self) {
            try await circle.friend.client.add("coach_athlete_relationships",
                ["coach_id": circle.coach.key, "athlete_id": circle.friend.key, "status": "active"])
        }
    }

    @Test("Access opens when the coach accepts and closes when either person ends it")
    func lifecycle() async throws {
        let circle = try await Circle()
        let athlete = circle.athlete, coach = circle.pendingCoach
        let workout = try await athlete.client.add("workouts", ["user_id": athlete.key, "workout_type": "lift", "started_at": "2026-12-01T10:00:00Z"])
        let match = ["id": try #require(workout["id"]?.stringValue)]
        func move(_ status: String, by person: LocalDatabase.Person) async -> Bool {
            ((try? await Circle.setStatus(status, coach: coach, athlete: athlete, by: person)) ?? 0) == 1
        }
        #expect(await coach.client.visible("workouts", match).isEmpty)
        #expect(await !move("active", by: athlete))
        #expect(await move("active", by: coach))
        #expect(await coach.client.visible("workouts", match).count == 1)
        #expect(await move("paused", by: coach))
        #expect(await coach.client.visible("workouts", match).isEmpty)
        #expect(await !move("active", by: athlete))
        #expect(await move("active", by: coach))
        #expect(await move("ended", by: athlete))
        #expect(await coach.client.visible("workouts", match).isEmpty)
        #expect(await !move("active", by: coach))
        #expect(await !move("pending", by: coach))
        #expect(await move("pending", by: athlete))
        #expect(await move("active", by: coach))
    }

    @Test("The people in a relationship can't be swapped, and only the coach sets the nickname")
    func fields() async throws {
        let circle = try await Circle()
        let match = ["coach_id": circle.coach.id.atlasId, "athlete_id": circle.athlete.id.atlasId]
        #expect(await circle.coach.client.changed("coach_athlete_relationships", match, set: ["athlete_id": circle.friend.key]) == 0)
        #expect(await circle.athlete.client.changed("coach_athlete_relationships", match, set: ["coach_id": circle.friend.key]) == 0)
        #expect(await circle.athlete.client.changed("coach_athlete_relationships", match, set: ["athlete_nickname": "Me"]) == 0)
        #expect(await circle.coach.client.changed("coach_athlete_relationships", match, set: ["athlete_nickname": "Sprinter"]) == 1)
        // An accepted relationship is ended, never deleted, and a coach can't delete a request.
        for person in [circle.coach, circle.athlete] { #expect(await person.client.removed("coach_athlete_relationships", match) == 0) }
        let request = ["coach_id": circle.pendingCoach.id.atlasId, "athlete_id": circle.athlete.id.atlasId]
        #expect(await circle.pendingCoach.client.removed("coach_athlete_relationships", request) == 0)
        #expect(await circle.athlete.client.removed("coach_athlete_relationships", request) == 1)
        for person in [circle.friend, circle.stranger, circle.formerCoach] {
            #expect(await person.client.visible("coach_athlete_relationships", match).isEmpty)
            #expect(await person.client.changed("coach_athlete_relationships", match, set: ["status": "ended"]) == 0)
            #expect(await person.client.removed("coach_athlete_relationships", match) == 0)
        }
        #expect(await circle.anonymous.visible("coach_athlete_relationships", match).isEmpty)
    }

    @Test("The app connects by code, disconnects, and can ask the same coach again")
    func app() async throws {
        let athlete = try await LocalDatabase.person(), coach = try await LocalDatabase.person()
        let profile = try await coach.client.add("profiles", ["id": coach.key, "email": "coach@atlas.invalid", "full_name": "Sam", "role": "coach"])
        let code = try #require(profile["coach_code"]?.intValue)
        // A coach can also have a coach. Asking for one must not change their role.
        try await athlete.client.add("profiles", ["id": athlete.key, "email": "athlete@atlas.invalid", "role": "coach"])
        let service = CoachService(supabase: athlete.client)
        await service.connect(athleteId: athlete.id, coachCode: 1)
        #expect(service.connection == nil && service.errorMessage != nil)
        await service.connect(athleteId: athlete.id, coachCode: code)
        #expect(service.errorMessage == nil)
        #expect(service.connection?.status == "pending" && service.connection?.coach?.full_name == "Sam")
        #expect(await athlete.client.visible("profiles", ["id": athlete.id.atlasId]).first?["role"] == "coach")

        // A canceled request is gone, so the coach can't accept it later.
        await service.disconnect(athleteId: athlete.id)
        await service.loadConnection(athleteId: athlete.id)
        #expect(service.connection == nil)
        #expect(((try? await Circle.setStatus("active", coach: coach, athlete: athlete, by: coach)) ?? 0) == 0)
        #expect(await coach.client.visible("coach_athlete_relationships", ["athlete_id": athlete.id.atlasId]).isEmpty)
        await service.connect(athleteId: athlete.id, coachCode: code)
        try await Circle.setStatus("active", coach: coach, athlete: athlete, by: coach)
        await service.loadConnection(athleteId: athlete.id)
        #expect(service.connection?.status == "active")
        try await Circle.setStatus("paused", coach: coach, athlete: athlete, by: coach)
        await service.disconnect(athleteId: athlete.id)
        await service.loadConnection(athleteId: athlete.id)
        #expect(service.connection == nil)
        await service.connect(athleteId: athlete.id, coachCode: code)
        #expect(service.errorMessage == nil && service.connection?.status == "pending")
    }
}
