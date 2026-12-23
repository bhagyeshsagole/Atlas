import Foundation
import Supabase

/// Reads AI replies. The JSON can sit in a code block or follow a sentence, and
/// numbers can arrive as text.
enum AssistantReply {
    static func text(in data: Data) throws -> String? {
        let text = try JSONDecoder().decode(ClaudeProxyResponse.self, from: data).answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The outermost JSON object in the text.
    static func object(in text: String) -> [String: Any]? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8))) as? [String: Any]
    }

    static func workout(in text: String) -> ParsedWorkout? {
        guard let root = object(in: text) else { return nil }
        let exercises = (root["exercises"] as? [[String: Any]] ?? []).map { exercise in
            ParsedExercise(
                name: exercise["name"] as? String ?? "Exercise",
                muscleGroup: exercise["muscle_group"] as? String ?? "full_body",
                sets: (exercise["sets"] as? [[String: Any]] ?? []).enumerated().map { index, set in
                    let bodyweight = set["is_bodyweight"] as? Bool ?? false
                    return ParsedSet(
                        setNumber: count(set["set_number"]) ?? index + 1,
                        weightKg: bodyweight ? nil : weight(set["weight_kg"]),
                        weightLb: bodyweight ? nil : weight(set["weight_lb"]),
                        reps: count(set["reps"]),
                        isBodyweight: bodyweight,
                        holdDurationSeconds: count(set["hold_duration_seconds"])
                    )
                }
            )
        }
        return ParsedWorkout(title: root["title"] as? String ?? "Workout",
                             workoutType: root["workout_type"] as? String ?? "lift",
                             workoutSubtype: root["workout_subtype"] as? String,
                             exercises: exercises)
    }

    private static func number(_ value: Any?) -> Double? {
        let number = (value as? NSNumber)?.doubleValue
            ?? (value as? String).flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        return number.flatMap { $0.isFinite && abs($0) < 1_000_000 ? $0 : nil }
    }

    private static func count(_ value: Any?) -> Int? { number(value).map { Int($0.rounded()) } }
    private static func weight(_ value: Any?) -> Double? { number(value).flatMap { $0 == 0 ? nil : $0 } }
}

/// AI results saved for one account.
struct SavedInsights {
    struct Insight: Codable, Equatable, Sendable {
        let content: String
        let date: Date
    }

    let supabase: SupabaseClient

    // MARK: - Daily insight

    /// The newest insight from the local calendar day.
    func daily(for account: UUID, on date: Date = .now, calendar: Calendar = .current) async throws -> String? {
        struct Row: Decodable { let content: String }
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(24 * 60 * 60)
        let rows: [Row] = try await supabase
            .from("ai_insights")
            .select("content")
            .eq("user_id", value: account.atlasId)
            .eq("insight_type", value: "daily_mini")
            .gte("generated_at", value: Self.timestamp(start))
            .lt("generated_at", value: Self.timestamp(end))
            .order("generated_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return rows.first?.content
    }

    func saveDaily(_ content: String, context: AnyJSON, for account: UUID) async throws {
        try await insert(type: "daily_mini", content: content, context: context, date: .now, for: account)
    }

    // MARK: - Exercise analysis

    static func key(for account: UUID) -> String { "exercise-insights-\(account.atlasId).json" }

    /// Reads this device first. The server copy lets another device show the same analysis.
    func analysis(of exercise: UUID, for account: UUID) async throws -> Insight? {
        if let saved = local(account)[exercise] { return saved }
        struct Row: Decodable { let content: String; let generated_at: Date }
        let rows: [Row] = try await supabase
            .from("ai_insights")
            .select("content, generated_at")
            .eq("user_id", value: account.atlasId)
            .eq("insight_type", value: "exercise_analysis")
            .eq("data_snapshot->>exercise_id", value: exercise.atlasId)
            .order("generated_at", ascending: false)
            .limit(1)
            .execute()
            .value
        return rows.first.map { Insight(content: $0.content, date: $0.generated_at) }
    }

    func saveAnalysis(_ insight: Insight, of exercise: UUID, for account: UUID) async throws {
        var saved = local(account)
        saved[exercise] = insight
        ProtectedFileStore.save(saved, key: Self.key(for: account))
        try await insert(type: "exercise_analysis", content: insight.content,
                         context: .object(["exercise_id": .string(exercise.atlasId)]), date: insight.date, for: account)
    }

    private func local(_ account: UUID) -> [UUID: Insight] {
        ProtectedFileStore.load([UUID: Insight].self, key: Self.key(for: account)) ?? [:]
    }

    private func insert(type: String, content: String, context: AnyJSON, date: Date, for account: UUID) async throws {
        /// `data_snapshot` must be a JSON object. A string of JSON can't be searched by key.
        struct Row: Encodable {
            let user_id: String
            let insight_type: String
            let content: String
            let data_snapshot: AnyJSON
            let generated_at: String
        }
        try await supabase.from("ai_insights").insert(Row(
            user_id: account.atlasId, insight_type: type, content: content,
            data_snapshot: context, generated_at: Self.timestamp(date)
        )).execute()
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().dateSeparator(.dash)
            .time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }
}
