import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-283 and F-284 data export", .serialized)
struct OwnedExportTests {
    /// One row in every exported table, for one person.
    private func fill(_ person: LocalDatabase.Person, coach: LocalDatabase.Person, friend: LocalDatabase.Person) async throws {
        let db = person.client, owner: Row = ["user_id": person.key]
        func own(_ row: Row) -> Row { owner.merging(row) { $1 } }
        let exercise = AnyJSON.string(try await db.defaultExercise())
        let workout = try await db.add("workouts", own(["workout_type": "run", "started_at": "2026-12-01T10:00:00Z"]))["id"]!
        try await db.add("workout_sets", ["workout_id": workout, "exercise_id": exercise, "set_number": 1, "weight_lb": 185, "reps": 5])
        try await db.add("run_details", ["workout_id": workout, "distance_km": 5])
        try await db.add("climbing_logs", own(["workout_id": workout, "grade_system": "v_scale", "grade": "V4", "attempts": 2, "result": "send"]))
        try await db.add("workout_scorecards", own(["workout_id": workout, "overall_score": 8, "muscle_scores": [], "next_targets": []]))
        try await db.add("food_logs", own(["meal_type": "lunch", "description": "=HYPERLINK(\"http://x.invalid\")", "calories": 400]))
        try await db.add("health_metrics", own(["date": "2026-12-01", "sleep_hours": 7.5, "readiness_score": "green"]))
        try await db.add("nutrition_goals", own(["daily_calorie_target": 2400, "daily_protein_target_g": 160]))
        try await db.add("usernames", own(["username": .string("u" + String(person.id.atlasId.prefix(8)))]))
        try await db.add("exercises", ["name": "Sled drag", "muscle_group": "quads", "category": "compound", "is_default": false, "created_by": person.key])
        try await db.add("exercise_notes", own(["exercise_id": exercise, "note_text": "Brace first"]))
        let template = try await db.add("workout_templates", own(["name": "Push", "workout_type": "lift"]))["id"]!
        try await db.add("template_exercises", ["template_id": template, "exercise_id": exercise, "display_order": 0, "default_sets": 3])
        let group = try await db.add("template_groups", own(["name": "Upper"]))["id"]!
        try await db.add("template_group_items", ["group_id": group, "template_id": template, "sort_order": 0])
        try await db.add("pr_goals", own(["exercise_id": exercise, "target_weight_lb": 225, "starting_weight_lb": 185, "started_at": "2026-12-01"]))
        try await db.add("run_goals", own(["goal_type": "distance", "target_distance_km": 5]))
        try await db.add("ai_insights", own(["insight_type": "exercise_analysis", "content": "Good session"]))
        try await db.add("saved_videos", own(["youtube_video_id": "abc", "title": "Squat", "thumbnail_url": "https://x.invalid/a.jpg"]))
        try await db.add("friend_notification_preferences", own(["friend_id": friend.key, "muted": true]))
        try await db.add("social_shares", ["from_user_id": person.key, "to_user_id": friend.key, "share_type": "workout", "payload": [:]])
        try await db.add("coach_messages", ["sender_id": person.key, "recipient_id": coach.key, "content": "Done"])
        try await fillNewTables(person, coach: coach, friend: friend, workout: workout)
    }

    private func fillNewTables(_ person: LocalDatabase.Person, coach: LocalDatabase.Person, friend: LocalDatabase.Person, workout: AnyJSON) async throws {
        let db = person.client, edited: Row = ["edited_at": "2026-12-01T10:00:00Z"]
        func new(_ table: String, _ row: Row) async throws {
            try await db.from(table).insert(row.merging(["id": .string(UUID().atlasId)]) { $1 }, returning: .minimal).execute()
        }
        try await new("athlete_records", edited.merging(["kind": "gear", "payload": ["name": "Goggles"], "happened_at": "2026-12-01T10:00:00Z"]) { $1 })
        try await new("journal_entries", edited.merging(["day": "2026-12-01", "tag": "alcohol", "level": 2]) { $1 })
        try await db.from("assistant_keys").insert(["id": .string(UUID().atlasId), "name": "Claude", "key_hash": .string(AssistantStore.hash(person.key.description))] as Row, returning: .minimal).execute()
        try await db.from("journal_days").insert(edited.merging(["day": "2026-12-01"]) { $1 }, returning: .minimal).execute()
        try await new("intake_logs", edited.merging(["kind": "caffeine", "amount": 95, "logged_at": "2026-12-01T10:00:00Z"]) { $1 })
        try await new("body_weights", edited.merging(["day": "2026-12-01", "kg": 80]) { $1 })
        try await db.from("nutrition_days").insert(edited.merging(["day": "2026-12-01", "is_complete": true]) { $1 }, returning: .minimal).execute()
        try await db.from("workout_extras").insert(edited.merging(["workout_id": workout, "effort": 7]) { $1 }, returning: .minimal).execute()
        struct Access: Encodable { var viewer: UUID, as_role = "friend", metrics = ["workouts"] }
        try await db.rpc("set_access", params: Access(viewer: friend.id)).execute()
        try await new("item_comments", ["athlete_id": person.key, "author_id": person.key, "anchor": "day", "anchor_day": "2026-12-01", "body": "Slept badly"])
        try await new("check_ins", ["athlete_id": person.key, "coach_id": coach.key, "week_start": "2026-11-30", "energy": 4])
        try await coach.client.from("coach_targets").insert(["id": .string(UUID().atlasId), "athlete_id": person.key, "coach_id": coach.key, "kind": "habit", "payload": ["text": "Walk"]] as Row, returning: .minimal).execute()
        let challenge = AnyJSON.string(UUID().atlasId)
        try await db.from("challenges").insert(["id": challenge, "creator_id": person.key, "title": "December", "metric": "sessions", "starts_at": "2026-12-01T00:00:00Z", "ends_at": "2026-12-31T00:00:00Z"] as Row, returning: .minimal).execute()
        try await db.from("challenge_members").insert(["challenge_id": challenge, "user_id": person.key, "status": "joined"] as Row, returning: .minimal).execute()
        try await new("session_invites", ["host_id": person.key, "guest_id": friend.key, "discipline": "bouldering", "starts_at": .string(Date.now.addingTimeInterval(86_400).formatted(.iso8601))])
        let story = UUID().atlasId
        try await db.from("stories").insert(["id": .string(story), "user_id": person.key, "image_path": .string("\(person.id.atlasId)/\(story).jpg")] as Row, returning: .minimal).execute()
        try await db.from("reactions").insert(["user_id": person.key, "item_kind": "story", "item_id": .string(story), "kind": "fire"] as Row, returning: .minimal).execute()
        struct Nudge: Encodable { var friend: UUID, what = "train" }
        try await db.rpc("send_nudge", params: Nudge(friend: friend.id)).execute()
        try await db.from("blocked_people").insert(["blocker_id": person.key, "blocked_id": .string((try await LocalDatabase.person()).id.atlasId)] as Row, returning: .minimal).execute()
    }

    /// Only the server writes these, so a signed-in account can't fill them here.
    private static let fromServer: Set = ["wearable_connections", "wearable_days", "wearable_workouts"]

    @Test("Every table is exported for its owner, without rows from friends or coached athletes", .localDatabase)
    func ownership() async throws {
        let circle = try await Circle()
        try await fill(circle.athlete, coach: circle.coach, friend: circle.friend)
        let service = DataExportService(client: circle.athlete.client)
        let owner = circle.athlete.id
        for table in DataExportService.tables {
            let rows = try await service.rows(of: table, ownedBy: owner)
            #expect(rows.isEmpty == Self.fromServer.contains(table.name), "\(table.name) is missing")
            #expect(rows.allSatisfy { $0["workouts"] == nil && $0["workout_templates"] == nil && $0["apns_token"] == nil }, "\(table.name)")
        }

        // The coach and the friend can see the athlete's workout and its sets, and own none of them.
        #expect(await circle.coach.client.visible("workout_sets", [:]).isEmpty == false)
        for person in [circle.coach, circle.friend] {
            let service = DataExportService(client: person.client)
            for table in DataExportService.tables {
                let rows = try await service.rows(of: table, ownedBy: person.id)
                let shared = ["users", "profiles", "friendships", "social_shares", "coach_athlete_relationships", "coach_messages",
                              "sharing_grants", "sharing_events", "item_comments", "check_ins", "coach_targets", "session_invites", "nudges"]
                #expect(rows.isEmpty || shared.contains(table.name), "\(table.name) leaks into the export of another account")
            }
        }
    }

    @Test("The archive has one spreadsheet per table and a count for each", .localDatabase)
    func archive() async throws {
        let circle = try await Circle()
        try await fill(circle.athlete, coach: circle.coach, friend: circle.friend)
        let result = try await DataExportService(client: circle.athlete.client).exportAllUserData(userId: circle.athlete.id)
        #expect(result.tableCounts.count == DataExportService.tables.count)
        let folder = result.fileURL.deletingPathExtension()
        let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appendingPathComponent("atlas-data-export.json"))) as? [String: Any])
        for table in DataExportService.tables {
            let rows = json[table.name] as? [Any] ?? (table.name == "users" ? [json["profile"] as Any] : [])
            #expect(rows.count == result.tableCounts[table.name], "\(table.name)")
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(table.name + ".csv").path) == !rows.isEmpty, "\(table.name)")
        }
        let meals = try String(contentsOf: folder.appendingPathComponent("food_logs.csv"), encoding: .utf8)
        #expect(meals.contains("'=HYPERLINK"))
        #expect(FileManager.default.fileExists(atPath: result.fileURL.path))
        DataExportService.removeArchives()
        #expect(!FileManager.default.fileExists(atPath: result.fileURL.path))
        await #expect(throws: DataExportService.ExportError.self) {
            try await DataExportService(client: circle.athlete.client).exportAllUserData(userId: circle.friend.id)
        }
    }

    @Test("A table the server doesn't have yet is left out, and any other failure stops the export")
    func missingTables() async throws {
        let account = UUID(), server = StubServer()
        defer { server.close() }
        server.signIn(account)
        for table in DataExportService.tables {
            server.on("/rest/v1/\(table.name)") { _ in
                table.isRecent ? .json(404, #"{"code":"PGRST205","message":"Could not find the table"}"#) : .counted(200, "[]", total: 0)
            }
        }
        let service = DataExportService(client: server.client())
        let counts = try await service.exportAllUserData(userId: account).tableCounts
        #expect(Set(counts.keys) == Set(DataExportService.tables.filter { !$0.isRecent }.map(\.name)))
        server.on("/rest/v1/journal_entries") { _ in .json(500, "{}") }
        await #expect(throws: (any Error).self) { try await service.exportAllUserData(userId: account) }
    }

    @Test("Paging follows the server's page size, and a short answer fails")
    func paging() async throws {
        let account = UUID()
        let server = StubServer()
        defer { server.close() }
        server.signIn(account)
        let table = try #require(DataExportService.tables.first { $0.name == "food_logs" })
        // The server gives at most 400 rows, though the app asks for 1000.
        server.on("/rest/v1/food_logs") { call in
            let start = Int(call.query["offset"] ?? "0") ?? 0
            let ids = (start..<min(start + 400, 1001)).map { #"{"id":"\#($0)"}"# }
            return .counted(200, "[" + ids.joined(separator: ",") + "]", total: 1001)
        }
        let service = DataExportService(client: server.client())
        let rows = try await service.rows(of: table, ownedBy: account)
        #expect(rows.compactMap { Int($0["id"] as? String ?? "") } == Array(0..<1001))
        let queries = server.calls(to: "/food_logs").map(\.query)
        #expect(queries.allSatisfy { $0["user_id"] == "eq.\(account.atlasId)" && $0["order"]?.hasSuffix("id.asc.nullslast") == true })

        server.on("/rest/v1/food_logs") { _ in .counted(200, "[]", total: 3) }
        await #expect(throws: DataExportService.ExportError.self) { try await service.rows(of: table, ownedBy: account) }
        server.on("/rest/v1/food_logs") { _ in .counted(200, #"{"message":"odd"}"#, total: 3) }
        await #expect(throws: DataExportService.ExportError.self) { try await service.rows(of: table, ownedBy: account) }
    }

    @Test("Spreadsheet cells keep numbers, quote separators and never start a formula", arguments: [
        ("-5", "-5"), ("+1.5", "+1.5"), ("=1+1", "'=1+1"), ("@cmd", "'@cmd"), ("-rest day", "'-rest day"),
        ("rice, dal", "\"rice, dal\""), ("say \"hi\"", "\"say \"\"hi\"\"\""), ("=A,B", "\"'=A,B\""), ("", ""), ("\tx", "'\tx")
    ])
    func cells(_ input: String, _ expected: String) {
        #expect(CSVExporter.escapeField(input) == expected)
    }
}
