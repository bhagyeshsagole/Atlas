import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-454, F-520 routines in a group", .localDatabase)
struct DBTemplateGroupItemsTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let template = try await circle.athlete.client.add("workout_templates", ["user_id": circle.athlete.key, "name": "Push", "workout_type": "lift"])
        let group = try await circle.athlete.client.add("template_groups", ["user_id": circle.athlete.key, "name": "Week"])
        let row = try await circle.athlete.client.add("template_group_items", ["group_id": group["id"]!, "template_id": template["id"]!])
        try await Contract(table: "template_group_items", owner: "group_id", change: ["sort_order": 3])
            .check(circle, row: row, match: ["group_id": group["id"]?.stringValue ?? "", "template_id": template["id"]?.stringValue ?? ""])
    }
}
