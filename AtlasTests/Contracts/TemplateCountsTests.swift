import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-351…F-355, F-453 exercise counts for routines")
struct TemplateCountsTests {
    @Test("Counts match the routines, including an empty one", .localDatabase)
    func counts() async throws {
        let person = try await LocalDatabase.person()
        let exercise = AnyJSON.string(try await person.client.defaultExercise())
        var expected: [UUID: Int] = [:]
        for size in [0, 1, 4] {
            let row = try await person.client.add("workout_templates", ["user_id": person.key, "name": .string("Size \(size)"), "workout_type": "lift"])
            let id = try #require(row["id"]?.stringValue)
            for order in 0..<size {
                try await person.client.add("template_exercises", ["template_id": .string(id), "exercise_id": exercise, "display_order": .integer(order)])
            }
            expected[try #require(UUID(uuidString: id))] = size
        }
        let service = ExerciseService(supabase: person.client)
        await service.loadTemplates(userId: person.id)
        #expect(service.templateCounts == expected)
    }

    @Test("Many routines take one count request, and none opens a routine")
    func requests() async throws {
        let account = UUID()
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        let rows = (0..<40).map { index in
            #"{"id":"\#(UUID())","user_id":"\#(account)","name":"R\#(index)","workout_type":"lift","created_at":"2026-12-01T10:00:00Z","updated_at":"2026-12-01T10:00:00Z","template_exercises":[{"count":\#(index)}]}"#
        }
        server.on("/rest/v1/workout_templates") { _ in .json(200, "[" + rows.joined(separator: ",") + "]") }
        for table in ["template_groups", "template_group_items"] { server.on("/rest/v1/" + table) { _ in .json(200, "[]") } }
        let service = ExerciseService(supabase: server.client())
        await service.loadTemplates(userId: account)
        #expect(service.templates.count == 40 && service.templateCounts.count == 40)
        #expect(Set(service.templateCounts.values) == Set(0..<40))
        #expect(server.calls(to: "/workout_templates").count == 2)
        #expect(server.calls(to: "/template_exercises").isEmpty)
    }
}
