import Foundation
import OSLog
import Supabase

// MARK: - DataExportService
//
// Every row the signed-in account owns, as one JSON file and one CSV per table, in a zip for ShareLink
// (GDPR Article 20).
//
// - Rows stay raw JSON, so a new column is exported without a change here.
// - Every read names its owner. Row policies also let an athlete read what friends and coached
//   athletes share, so a read without an owner would put other people's rows in this archive.
// - The server says how many rows there are. An export that comes up short fails.

actor DataExportService {

    static let shared = DataExportService()

    private let client: SupabaseClient

    init(client: SupabaseClient = SupabaseService.shared.client) {
        self.client = client
    }

    /// PostgREST page size. Supabase caps a single response (default max-rows
    /// 1000); paging keeps large accounts complete.
    private static let pageSize = 1000

    struct ExportResult: Sendable {
        /// A zip file in the temporary directory, ready for ShareLink.
        let fileURL: URL
        /// Row counts per table, for a human-readable "what's included" summary.
        let tableCounts: [String: Int]

        var totalRows: Int { tableCounts.values.reduce(0, +) }
    }

    enum ExportError: LocalizedError {
        case notAuthenticated
        case packagingFailed
        case incomplete

        var errorDescription: String? {
            switch self {
            case .notAuthenticated:
                return "Your session has expired. Sign in again to export your data."
            case .packagingFailed, .incomplete:
                return "Atlas couldn't package your export. Please try again."
            }
        }
    }

    struct Table: Sendable {
        enum Owner: Sendable {
            case column(String)
            /// The table has no owner. Its parent row does.
            case parent(String, column: String = "user_id")
            /// Rows between two people. Either one can export them.
            case either(String, String)
        }

        let name: String
        let owner: Owner
        /// Unique together, so a page never repeats or skips a row.
        let order: [String]
        var columns = "*"
        /// The server may not have the table yet. The export then leaves it out instead of failing.
        var isRecent = false
    }

    static let tables: [Table] = [
        Table(name: "users", owner: .column("id"), order: ["id"]),
        // Leaves out apns_token, which is Apple's address for the phone.
        Table(name: "profiles", owner: .column("id"), order: ["id"],
              columns: "id,email,full_name,avatar_url,role,coach_code,notify_friend_workouts,notify_friend_meals,created_at,updated_at"),
        Table(name: "usernames", owner: .column("user_id"), order: ["user_id"]),
        Table(name: "nutrition_goals", owner: .column("user_id"), order: ["created_at", "id"]),
        Table(name: "food_logs", owner: .column("user_id"), order: ["logged_at", "id"]),
        Table(name: "health_metrics", owner: .column("user_id"), order: ["date", "id"]),
        Table(name: "workouts", owner: .column("user_id"), order: ["started_at", "id"]),
        Table(name: "workout_sets", owner: .parent("workouts"), order: ["workout_id", "set_number", "id"]),
        Table(name: "run_details", owner: .parent("workouts"), order: ["workout_id", "id"]),
        Table(name: "climbing_logs", owner: .column("user_id"), order: ["logged_at", "id"]),
        Table(name: "workout_scorecards", owner: .column("user_id"), order: ["created_at", "id"]),
        Table(name: "exercises", owner: .column("created_by"), order: ["name", "id"]),
        Table(name: "exercise_notes", owner: .column("user_id"), order: ["exercise_id"]),
        Table(name: "workout_templates", owner: .column("user_id"), order: ["created_at", "id"]),
        Table(name: "template_exercises", owner: .parent("workout_templates"), order: ["template_id", "display_order", "id"]),
        Table(name: "template_groups", owner: .column("user_id"), order: ["created_at", "id"]),
        Table(name: "template_group_items", owner: .parent("template_groups"), order: ["group_id", "sort_order", "template_id"]),
        Table(name: "pr_goals", owner: .column("user_id"), order: ["created_at", "id"]),
        Table(name: "run_goals", owner: .column("user_id"), order: ["created_at", "id"]),
        Table(name: "ai_insights", owner: .column("user_id"), order: ["generated_at", "id"]),
        Table(name: "saved_videos", owner: .column("user_id"), order: ["added_at", "id"]),
        Table(name: "friendships", owner: .either("from_user", "to_user"), order: ["created_at", "id"]),
        Table(name: "friend_notification_preferences", owner: .column("user_id"), order: ["friend_id"]),
        Table(name: "social_shares", owner: .either("from_user_id", "to_user_id"), order: ["created_at", "id"]),
        Table(name: "coach_athlete_relationships", owner: .either("athlete_id", "coach_id"), order: ["created_at", "id"]),
        Table(name: "coach_messages", owner: .either("sender_id", "recipient_id"), order: ["created_at", "id"]),
        recent("athlete_records", .column("user_id"), ["kind", "id"]),
        recent("journal_entries", .column("user_id"), ["day", "id"]),
        recent("journal_days", .column("user_id"), ["day"]),
        recent("intake_logs", .column("user_id"), ["logged_at", "id"]),
        recent("body_weights", .column("user_id"), ["day", "id"]),
        recent("nutrition_days", .column("user_id"), ["day"]),
        recent("workout_extras", .column("user_id"), ["workout_id"]),
        recent("sharing_grants", .either("owner_id", "viewer_id"), ["owner_id", "viewer_id", "role", "metric"]),
        recent("sharing_events", .column("owner_id"), ["id"]),
        recent("item_comments", .either("athlete_id", "author_id"), ["created_at", "id"]),
        recent("check_ins", .either("athlete_id", "coach_id"), ["week_start", "id"]),
        recent("coach_targets", .either("athlete_id", "coach_id"), ["created_at", "id"]),
        recent("challenges", .column("creator_id"), ["starts_at", "id"]),
        recent("challenge_members", .column("user_id"), ["challenge_id"]),
        recent("session_invites", .either("host_id", "guest_id"), ["starts_at", "id"]),
        recent("stories", .column("user_id"), ["created_at", "id"]),
        recent("reactions", .column("user_id"), ["item_kind", "item_id"]),
        recent("nudges", .either("from_user", "to_user"), ["created_at", "id"]),
        recent("blocked_people", .column("blocker_id"), ["blocked_id"]),
        // Only these columns are readable. The sign-in tokens never leave the server.
        recent("wearable_connections", .column("user_id"), ["provider"], columns: "provider,status,connected_at,last_sync_at,consented_at,ask_at,assistants_at,height_cm,weight_kg,max_heart_rate"),
        // The hash of a key can't be read, and the key itself was only on the phone.
        recent("assistant_keys", .column("user_id"), ["created_at", "id"], columns: "id,name,shares_health,created_at,last_used_at"),
        recent("wearable_days", .column("user_id"), ["day", "provider"]),
        recent("wearable_workouts", .column("user_id"), ["started_at", "id"])
    ]

    private static func recent(_ name: String, _ owner: Table.Owner, _ order: [String], columns: String = "*") -> Table {
        Table(name: name, owner: owner, order: order, columns: columns, isRecent: true)
    }

    // MARK: - Public

    /// Fetches the full account dataset and returns a shareable zip archive.
    func exportAllUserData(userId: UUID) async throws -> ExportResult {
        guard client.auth.currentUser?.id == userId else {
            throw ExportError.notAuthenticated
        }
        AppLogger.data.info("[DataExport] starting export")
        Self.removeArchives()

        // 1. Fetch every table.
        var archive: [String: Any] = [:]
        var csvFiles: [(name: String, contents: String)] = []
        var counts: [String: Int] = [:]

        for table in Self.tables {
            let rows: [[String: Any]]
            do { rows = try await self.rows(of: table, ownedBy: userId) } catch {
                guard table.isRecent, SupabaseBackend.problem(error) as? Problem == .notDeployed else { throw error }
                continue
            }
            counts[table.name] = rows.count
            if table.name == "users" {
                // Single profile object, not an array.
                archive["profile"] = rows.first ?? NSNull()
            } else {
                archive[table.name] = rows
            }
            if !rows.isEmpty {
                csvFiles.append((name: "\(table.name).csv", contents: csv(from: rows)))
            }
        }
        guard client.isSignedIn(as: userId) else { throw ExportError.notAuthenticated }

        archive["export_metadata"] = metadata(tableCounts: counts)

        // 2. Serialize + package into a single zip.
        let jsonData = try JSONSerialization.data(
            withJSONObject: archive,
            options: [.prettyPrinted, .sortedKeys]
        )
        let fileURL = try package(jsonData: jsonData, csvFiles: csvFiles, counts: counts)

        AppLogger.data.info("[DataExport] finished export: \(counts.values.reduce(0, +)) rows")
        return ExportResult(fileURL: fileURL, tableCounts: counts)
    }

    // MARK: - Fetch

    func rows(of table: Table, ownedBy account: UUID) async throws -> [[String: Any]] {
        var all: [[String: Any]] = []
        while true {
            var columns = table.columns
            if case .parent(let parent, let column) = table.owner { columns += ",\(parent)!inner(\(column))" }
            let filter = client.from(table.name).select(columns, count: .exact)
            var query: PostgrestTransformBuilder = switch table.owner {
            case .column(let column): filter.eq(column, value: account.atlasId)
            case .parent(let parent, let column): filter.eq("\(parent).\(column)", value: account.atlasId)
            case .either(let first, let second): filter.or("\(first).eq.\(account.atlasId),\(second).eq.\(account.atlasId)")
            }
            for column in table.order { query = query.order(column) }
            let response = try await query.range(from: all.count, to: all.count + Self.pageSize - 1).execute()

            guard let page = try JSONSerialization.jsonObject(with: response.data) as? [[String: Any]],
                  let total = response.count else { throw ExportError.incomplete }
            all += page.map { row in
                guard case .parent(let parent, _) = table.owner else { return row }
                return row.filter { $0.key != parent }
            }
            if all.count >= total { return all }
            // The server can return less than a full page, so only an empty one means rows are missing.
            if page.isEmpty { throw ExportError.incomplete }
        }
    }

    // MARK: - CSV

    private func csv(from rows: [[String: Any]]) -> String {
        // Stable, deterministic column order: keys sorted, first-seen wins so a
        // row that carries an extra key still contributes it to the header.
        var headers: [String] = []
        var seen = Set<String>()
        for row in rows {
            for key in row.keys.sorted() where !seen.contains(key) {
                seen.insert(key)
                headers.append(key)
            }
        }
        return CSVExporter.generate(from: rows, headers: headers) { row in
            headers.map { Self.stringify(row[$0]) }
        }
    }

    private static func stringify(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value),
           let string = String(data: data, encoding: .utf8) {
            return string
        }
        return String(describing: value)
    }

    // MARK: - Metadata

    private func metadata(tableCounts: [String: Int]) -> [String: Any] {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        return [
            "app": "Atlas",
            "generated_at": Date().formatted(.iso8601),
            "app_version": version,
            "build": build,
            "format_version": 2,
            "description": "Complete export of your Atlas account data (GDPR Article 20 data portability).",
            "notes": "Timestamps are ISO 8601. Strength loads are stored in both kilograms and pounds where available. This archive is a copy. Deleting it does not affect your account.",
            "row_counts": tableCounts,
        ]
    }

    // MARK: - Packaging

    private func package(
        jsonData: Data,
        csvFiles: [(name: String, contents: String)],
        counts: [String: Int]
    ) throws -> URL {
        let fileManager = FileManager.default
        let stamp = Date().formatted(.iso8601)
            .replacingOccurrences(of: ":", with: "-")
        let container = fileManager.temporaryDirectory
            .appendingPathComponent(Self.folderPrefix + stamp, isDirectory: true)
        // The inner folder name becomes the zip's root folder and the zip's name.
        let payload = container.appendingPathComponent("Atlas Data Export", isDirectory: true)

        try? fileManager.removeItem(at: container)
        try fileManager.createDirectory(at: payload, withIntermediateDirectories: true)

        try jsonData.write(to: payload.appendingPathComponent("atlas-data-export.json"), options: [.atomic, .completeFileProtection])
        for file in csvFiles {
            try file.contents.data(using: .utf8)?
                .write(to: payload.appendingPathComponent(file.name), options: [.atomic, .completeFileProtection])
        }
        try readme(counts: counts).data(using: .utf8)?
            .write(to: payload.appendingPathComponent("README.txt"), options: [.atomic, .completeFileProtection])

        return try zip(directory: payload)
    }

    /// Zip a directory with no third-party dependency. `NSFileCoordinator`'s
    /// `.forUploading` option hands back a temporary zip of the directory; we
    /// copy it out before the coordinated block returns.
    private func zip(directory: URL) throws -> URL {
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var thrownError: Error?
        var result: URL?

        coordinator.coordinate(
            readingItemAt: directory,
            options: [.forUploading],
            error: &coordinationError
        ) { zippedURL in
            let destination = directory.deletingLastPathComponent()
                .appendingPathComponent(directory.lastPathComponent + ".zip")
            do {
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.copyItem(at: zippedURL, to: destination)
                result = destination
            } catch {
                thrownError = error
            }
        }

        if let coordinationError { throw coordinationError }
        if let thrownError { throw thrownError }
        guard let result else { throw ExportError.packagingFailed }
        return result
    }

    private func readme(counts: [String: Int]) -> String {
        let tables = Self.tables.map { "\($0.name.padding(toLength: 34, withPad: " ", startingAt: 0))\(counts[$0.name] ?? 0)" }
        return """
        Atlas data export
        =================

        A copy of the data Atlas stores for your account (GDPR Article 20).

        Files
        -----
        atlas-data-export.json  Everything below in one file
        *.csv                   One spreadsheet for each table that has rows
        README.txt              This file

        Rows in each table
        ------------------
        \(tables.joined(separator: "\n"))

        Notes
        -----
        Timestamps are in ISO 8601 format.
        Strength loads are stored in both kilograms and pounds where available.
        In the CSV files, text that starts with =, +, - or @ has an apostrophe in front, so a
        spreadsheet shows it as text. The JSON file has the original text.
        Feedback you sent and error reports are not included. The app can send them but not read them back.
        This is a copy. Deleting it does not change your account.
        """
    }

    // MARK: - Clean up

    private static let folderPrefix = "AtlasExport-"

    /// An archive holds health and meal data. It goes before the next export and at sign-out.
    static func removeArchives() {
        let files = FileManager.default
        let folder = files.temporaryDirectory
        for name in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(folderPrefix) {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
    }
}
