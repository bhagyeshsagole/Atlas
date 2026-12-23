import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-455, F-521 routine groups", .localDatabase)
struct DBTemplateGroupsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("template_groups", ["user_id": circle.athlete.key, "name": "Week"])
        try await Contract(table: "template_groups", change: ["name": "Deload week"]).check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
        await #expect(throws: PostgrestError.self) { try await circle.athlete.client.add("template_groups", ["user_id": circle.athlete.key, "name": "   "]) }
    }

    @Test("The app creates a group, adds and removes a routine, and deletes only the group")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        let service = ExerciseService(supabase: athlete.client)
        let template = try await athlete.client.add("workout_templates", ["user_id": athlete.key, "name": "Push", "workout_type": "lift"])
        let templateID = try #require(UUID(uuidString: template["id"]?.stringValue ?? ""))
        await service.loadTemplates(userId: athlete.id)
        let group = try #require(await service.createTemplateGroup(name: "Week", userId: athlete.id))
        #expect(await service.setTemplate(templateID, in: group.id, included: true))
        await service.loadTemplateGroups(userId: athlete.id)
        #expect(service.templates(in: try #require(service.templateGroups.first)).map(\.id) == [templateID])
        #expect(await service.setTemplate(templateID, in: group.id, included: false))
        await service.deleteTemplateGroup(id: group.id)
        #expect(await athlete.client.visible("template_groups", [:]).isEmpty)
        #expect(await athlete.client.visible("workout_templates", [:]).count == 1)
    }
}
