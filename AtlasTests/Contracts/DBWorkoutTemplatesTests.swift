import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-460, F-539…F-542 routines", .localDatabase)
struct DBWorkoutTemplatesTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let template = try await circle.athlete.client.add("workout_templates", ["user_id": circle.athlete.key, "name": "Push", "workout_type": "lift"])
        try await Contract(table: "workout_templates", change: ["name": "Heavy push"])
            .check(circle, row: template, match: ["id": try #require(template["id"]?.stringValue)])
    }

    @Test("The app builds, renames and deletes a routine with its exercises")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let service = ExerciseService(supabase: athlete.client)
        let template = try await athlete.client.add("workout_templates", ["user_id": athlete.key, "name": "Push", "workout_type": "lift"])
        let id = try #require(UUID(uuidString: template["id"]?.stringValue ?? ""))
        await service.loadExercises(userId: athlete.id)
        let exercises = service.exercises.prefix(3)
        #expect(exercises.count == 3)
        for (index, exercise) in exercises.enumerated() {
            try await athlete.client.add("template_exercises", ["template_id": .string(id.atlasId), "exercise_id": .string(exercise.id.atlasId), "display_order": .integer(index)])
        }
        let detail = await service.loadTemplateDetail(templateId: id)
        #expect(detail?.exercises.map(\.exercise.id) == exercises.map(\.id))
        await service.updateTemplateName(templateId: id, name: "Heavy push")
        #expect(await athlete.client.visible("workout_templates", ["id": id.atlasId]).first?["name"] == "Heavy push")
        await service.deleteTemplate(templateId: id)
        #expect(await athlete.client.visible("workout_templates", [:]).isEmpty)
        #expect(await athlete.client.visible("template_exercises", [:]).isEmpty)
    }
}
