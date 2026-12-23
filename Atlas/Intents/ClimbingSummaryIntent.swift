import OSLog
import AppIntents
import Foundation
import Supabase

/// Answers both shapes of climbing question with one intent, to stay well inside Apple's
/// 10-App-Shortcut budget:
///   - no grade  → "what's the hardest grade I've climbed"
///   - a grade   → "how many V3s have I sent this month"
struct ClimbingSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Climbing Summary"
    static let description = IntentDescription(
        "Reports your hardest send, or how many of a given grade you've climbed."
    )

    @Parameter(title: "Grade", description: "For example V3. Leave empty for your hardest send.")
    var grade: ClimbGradeEntity?

    @Parameter(title: "Timeframe", default: .allTime)
    var timeframe: TimeframeEnum

    @Parameter(title: "Month")
    var month: Date?

    static var parameterSummary: some ParameterSummary {
        When(\.$grade, .hasAnyValue) {
            Summary("Count my \(\.$grade) climbs in \(\.$timeframe)")
        } otherwise: {
            Summary("Show my hardest climb in \(\.$timeframe)")
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        var requestedMonth = month
        if timeframe == .specificMonth, requestedMonth == nil {
            requestedMonth = try await $month.requestValue("Which month?")
        }

        guard let userId = UUID(uuidString: SupabaseService.shared.currentUserId) else {
            return .result(dialog: "Open Atlas to sign in first.")
        }

        let interval = timeframe.dateInterval(month: requestedMonth)
        let climbs = try await EntityLookup.load {
            try await ClimbingIntentDataService.load(interval: interval, userId: userId)
        }
        let when = timeframe.spokenDescription(month: requestedMonth)

        guard !climbs.isEmpty else {
            return .result(dialog: IntentDialog(stringLiteral: "I couldn't find any climbs logged \(when)."))
        }

        if let grade {
            return .result(dialog: IntentDialog(stringLiteral: Self.gradeDialog(grade: grade, climbs: climbs, when: when)))
        }
        return .result(dialog: IntentDialog(stringLiteral: Self.hardestDialog(climbs: climbs, when: when)))
    }

    static func gradeDialog(grade: ClimbGradeEntity, climbs: [ClimbRecord], when: String) -> String {
        let wanted = ClimbingIntentDataService.normalizeGrade(grade.grade)
        // Match the grade system too — Font "5" and YDS "5.5" are different climbs.
        let matches = climbs.filter {
            ClimbingIntentDataService.normalizeGrade($0.detail.baseGrade) == wanted
                && $0.detail.gradeSystem == grade.system.rawValue
        }
        guard !matches.isEmpty else {
            return "I couldn't find any \(grade.grade) climbs \(when)."
        }

        let sends = matches.filter(\.detail.isSend)
        let flashes = sends.filter { $0.detail.result == "flash" }
        let attempts = matches.reduce(0) { $0 + $1.detail.attempts }
        let label = grade.grade

        guard !sends.isEmpty else {
            return "You've tried \(label) \(matches.count) time\(matches.count == 1 ? "" : "s") \(when) across \(attempts) attempt\(attempts == 1 ? "" : "s"), but haven't sent one yet."
        }

        var text = "You've sent \(sends.count) \(label)\(sends.count == 1 ? "" : "s") \(when), from \(attempts) attempt\(attempts == 1 ? "" : "s")"
        if !flashes.isEmpty {
            text += " — \(flashes.count) flashed"
        }
        return text + "."
    }

    static func hardestDialog(climbs: [ClimbRecord], when: String) -> String {
        let sends = climbs.filter(\.detail.isSend)
        let total = "\(climbs.count) climb\(climbs.count == 1 ? "" : "s")"
        guard !sends.isEmpty else {
            // Everything logged was a project — say so rather than claiming a send.
            let tried = WorkoutEntity.ClimbDetail.hardest(climbs, \.detail).first
                .map { " The hardest you tried was \($0.detail.baseGrade)." } ?? ""
            return "You logged \(total) \(when) but haven't sent one yet.\(tried)"
        }
        let count = "You sent \(sends.count) of \(total)"
        let hardest = WorkoutEntity.ClimbDetail.hardest(sends, \.detail).map {
            "\($0.detail.baseGrade) on \($0.loggedAt.formatted(date: .abbreviated, time: .omitted))"
        }
        // Gym colors have no order, so there is no hardest one to name.
        guard !hardest.isEmpty else { return "\(count) \(when)." }
        let verb = hardest.count == 1 ? "send \(when) was" : "sends \(when) were"
        return "Your hardest \(verb) \(hardest.formatted(.list(type: .and))). \(count)."
    }
}

/// A climb plus when it happened. Reuses `WorkoutEntity.ClimbDetail` so grade ranking and
/// send/flash logic live in exactly one place.
struct ClimbRecord: Sendable {
    let detail: WorkoutEntity.ClimbDetail
    let loggedAt: Date
}

enum ClimbingIntentDataService {
    private struct ClimbLogRow: Decodable, Identifiable {
        let id: UUID
        let grade_system: String
        let grade: String
        let attempts: Int
        let result: String
        let logged_at: String
    }

    /// Every climb in the interval. `climbing_logs` carries `user_id` directly, so this needs no join through `workouts`.
    static func load(
        interval: DateInterval?, userId: UUID, in client: SupabaseClient = SupabaseService.shared.client
    ) async throws -> [ClimbRecord] {
        let rows: [ClimbLogRow] = try await Pages.all(of: 1_000) { first, last in
            var query = client
                .from("climbing_logs")
                .select("id, grade_system, grade, attempts, result, logged_at")
                .eq("user_id", value: userId.atlasId)
            if let interval {
                query = query
                    .gte("logged_at", value: interval.start.formatted(.iso8601))
                    .lt("logged_at", value: interval.end.formatted(.iso8601))
            }
            return try await query
                .order("logged_at", ascending: false).order("id")
                .range(from: first, to: last)
                .execute()
                .value
        }
        return rows.compactMap { row in
            Timestamp.date(row.logged_at).map {
                ClimbRecord(detail: .init(grade: row.grade, gradeSystem: row.grade_system, attempts: row.attempts, result: row.result),
                            loggedAt: $0)
            }
        }
    }

    /// Siri may hand back "v3", "V 3", or "V3." — compare on the bare scale + number.
    static func normalizeGrade(_ grade: String) -> String {
        grade.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
