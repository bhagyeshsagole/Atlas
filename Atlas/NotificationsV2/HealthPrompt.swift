import Foundation
import Supabase

/// Decides whether a workout that Health recorded needs a prompt to add its sets. Each workout asks once.
struct HealthPrompt {
    /// A workout older than this was finished while Atlas could not run. Asking now would be late.
    static let window: TimeInterval = 2 * 60 * 60
    /// A watch and a phone rarely start at the same second.
    static let margin: TimeInterval = 15 * 60
    private static let key = "notif.promptedWorkouts"

    var defaults = UserDefaults.standard

    private var asked: [String] { defaults.stringArray(forKey: Self.key) ?? [] }

    func isDue(_ workout: UUID, ended: Date, now: Date = .now) -> Bool {
        let age = now.timeIntervalSince(ended)
        return age >= 0 && age < Self.window && !asked.contains(workout.uuidString)
    }

    func record(_ workout: UUID) {
        defaults.set(Array((asked + [workout.uuidString]).suffix(20)), forKey: Self.key)
    }

    static func overlaps(_ first: DateInterval, _ second: DateInterval) -> Bool {
        first.start <= second.end.addingTimeInterval(margin) && second.start <= first.end.addingTimeInterval(margin)
    }

    /// True when this account already logged a workout at that time. Friends' workouts are visible to the
    /// same query, so it names the owner. It throws when the answer is unknown, because a wrong prompt
    /// asks for a workout that is already saved.
    static func isLogged(_ time: DateInterval, by account: UUID, in client: SupabaseClient) async throws -> Bool {
        struct Row: Decodable {
            let started_at: String
            let ended_at: String?
            let duration_seconds: Int?
        }
        // A signed-out request succeeds without rows, so it doesn't answer the question.
        guard client.isSignedIn(as: account) else { throw AuthError.sessionMissing }
        let rows: [Row] = try await client.from("workouts")
            .select("started_at, ended_at, duration_seconds")
            .eq("user_id", value: account.atlasId)
            .gte("started_at", value: time.start.addingTimeInterval(-12 * 60 * 60).formatted(.iso8601))
            .lte("started_at", value: time.end.addingTimeInterval(margin).formatted(.iso8601))
            .order("started_at", ascending: false)
            .limit(20)
            .execute()
            .value
        return rows.contains { row in
            guard let start = Timestamp.date(row.started_at) else { return false }
            let end = row.ended_at.flatMap(Timestamp.date) ?? start.addingTimeInterval(Double(row.duration_seconds ?? 0))
            return overlaps(time, DateInterval(start: start, end: max(start, end)))
        }
    }
}
