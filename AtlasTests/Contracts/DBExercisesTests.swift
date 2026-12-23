import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-440, F-468…F-473 exercises", .localDatabase)
struct DBExercisesTests {
    @Test("Default exercises are shared and read-only, and custom ones stay with the athlete and their coach")
    func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("exercises", [
            "name": "Zercher", "muscle_group": "quads", "category": "compound", "is_default": false, "created_by": circle.athlete.key])
        try await Contract(table: "exercises", owner: "created_by", coachReads: true, change: ["name": "Zercher squat"])
            .check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
        let shared = ["id": try await circle.athlete.client.defaultExercise()]
        #expect(await circle.stranger.client.visible("exercises", shared).count == 1)
        #expect(await circle.athlete.client.changed("exercises", shared, set: ["name": "Mine"]) == 0)
        #expect(await circle.athlete.client.removed("exercises", shared) == 0)
        await #expect(throws: PostgrestError.self) {
            try await circle.athlete.client.add("exercises", ["name": "Fake default", "muscle_group": "quads", "category": "compound", "is_default": true])
        }
    }

    @Test("The app creates an exercise in every muscle group it offers")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let service = ExerciseService(supabase: athlete.client)
        for group in MuscleGroup.allCases {
            let created = await service.createExercise(name: "Custom " + group.rawValue, muscleGroup: group.rawValue, category: "compound", userId: athlete.id)
            #expect(created?.muscle_group == group.rawValue, "\(group.rawValue)")
        }
        await service.loadExercises(userId: athlete.id)
        let all = service.exercises
        #expect(all.filter(\.is_default).count > 50)
        #expect(all.filter { $0.created_by == athlete.id }.count == MuscleGroup.allCases.count)
    }
}
