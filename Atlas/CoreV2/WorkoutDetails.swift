import Foundation
import Supabase

/// Reads and changes one saved workout. Friends' and coached athletes' rows are visible too, so every
/// request names the owner.
struct WorkoutDetails {
    let account: UUID
    let client: SupabaseClient

    struct Workout: Decodable, Identifiable {
        let id: UUID
        let workout_type: String
        let workout_subtype: String?
        let title: String?
        let started_at: String
        let ended_at: String?
        let duration_seconds: Int?
        let calories_burned: Double?
        let notes: String?
        let apple_health_id: String?
        fileprivate let workout_sets: [LoggedRow]
        fileprivate let climbing_logs: [Climb]
        fileprivate let run_details: Run?

        var startedAt: Date? { Timestamp.date(started_at) }

        var run: RunStats? {
            run_details.map {
                RunStats(distanceKm: $0.distance_km, avgPaceSecPerKm: $0.avg_pace_sec_per_km,
                         avgHeartRate: $0.avg_heart_rate, elevationGainM: $0.elevation_gain_m)
            }
        }

        var climbs: [Climb] { climbing_logs.sorted { ($0.loggedAt ?? .distantPast) < ($1.loggedAt ?? .distantPast) } }

        /// In the order they were done. A row without a weight and without reps isn't a set.
        var exercises: [ExerciseBlock] {
            // Older saves gave all their sets one time. For those, the order in which they arrive decides.
            let rows = workout_sets
                .filter { $0.pounds != nil || $0.reps != nil }
                .enumerated()
                .sorted { ($0.element.created_at, $0.element.set_number, $0.offset) < ($1.element.created_at, $1.element.set_number, $1.offset) }
                .map(\.element)
            var order: [UUID] = []
            for row in rows where !order.contains(row.exercise_id) { order.append(row.exercise_id) }
            let grouped = Dictionary(grouping: rows, by: \.exercise_id)
            return order.compactMap { id in
                grouped[id].map { sets in
                    ExerciseBlock(id: id, name: sets.first?.exercises?.name ?? "Exercise", muscle: sets.first?.exercises?.muscle_group,
                                  sets: sets.sorted { $0.set_number < $1.set_number })
                }
            }
        }
    }

    struct ExerciseBlock: Identifiable {
        let id: UUID
        let name: String
        let muscle: String?
        let sets: [LoggedRow]
    }

    struct LoggedRow: Decodable, Identifiable {
        struct Name: Decodable {
            let name: String
            let muscle_group: String?
        }
        let id: UUID
        let exercise_id: UUID
        let set_number: Int
        let weight_lb: Double?
        let weight_kg: Double?
        let reps: Int?
        let is_warmup: Bool?
        let is_each_hand: Bool?
        let created_at: String
        let exercises: Name?

        var pounds: Double? { weight_lb ?? weight_kg.map(WeightConversion.lb(fromKg:)) }
    }

    struct Climb: Decodable, Identifiable {
        let id: UUID
        let grade: String
        let grade_system: String
        let attempts: Int
        let result: String
        let logged_at: String?

        var loggedAt: Date? { logged_at.flatMap(Timestamp.date) }
        var baseGrade: String { ClimbingGradeSystem.baseGrade(grade) }
    }

    fileprivate struct Run: Decodable {
        let distance_km: Double
        let avg_pace_sec_per_km: Int?
        let avg_heart_rate: Int?
        let elevation_gain_m: Double?
    }

    // MARK: - Read

    private func query() -> PostgrestFilterBuilder {
        client.from("workouts")
            .select("""
            id, workout_type, workout_subtype, title, started_at, ended_at, duration_seconds, calories_burned, notes, apple_health_id, \
            workout_sets(id, exercise_id, set_number, weight_lb, weight_kg, reps, is_warmup, is_each_hand, created_at, exercises(name, muscle_group)), \
            climbing_logs(id, grade, grade_system, attempts, result, logged_at), \
            run_details(distance_km, avg_pace_sec_per_km, avg_heart_rate, elevation_gain_m)
            """)
            .eq("user_id", value: account.atlasId)
    }

    /// Nil when this account has no such workout. Throws when the answer is unknown.
    func workout(_ id: UUID) async throws -> Workout? {
        let rows: [Workout] = try await query().eq("id", value: id).limit(1).execute().value
        return rows.first
    }

    /// The saved workout that belongs to a Health workout.
    func workout(health id: UUID) async throws -> Workout? {
        let rows: [Workout] = try await query().in("apple_health_id", values: Self.stored(id)).limit(1).execute().value
        return rows.first
    }

    /// The app stores Health IDs in lowercase. Some older rows are in uppercase, and the comparison is exact.
    private static func stored(_ id: UUID) -> [String] { [id.atlasId, id.uuidString] }

    /// The workouts that started on this local day, newest first.
    func day(_ date: Date, calendar: Calendar = .current) async throws -> [Workout] {
        guard let day = calendar.dateInterval(of: .day, for: date) else { return [] }
        return try await query()
            .gte("started_at", value: day.start.formatted(.iso8601))
            .lt("started_at", value: day.end.formatted(.iso8601))
            .order("started_at", ascending: false)
            .execute().value
    }

    // MARK: - Change

    enum Failure: Error { case notFound }

    private struct Row: Decodable { let id: UUID }

    func rename(_ id: UUID, to title: String) async throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let changed: [Row] = try await client.from("workouts")
            .update(["title": title])
            .eq("id", value: id).eq("user_id", value: account.atlasId)
            .select("id")
            .execute().value
        if changed.isEmpty { throw Failure.notFound }
    }

    private func savedID(for health: UUID) async throws -> UUID? {
        let rows: [Row] = try await client.from("workouts").select("id")
            .eq("user_id", value: account.atlasId).in("apple_health_id", values: Self.stored(health))
            .limit(1).execute().value
        return rows.first?.id
    }

    /// The saved workout that belongs to a Health workout. It is created when there is none.
    func saved(for health: WorkoutFeedItem) async throws -> UUID {
        struct New: Encodable {
            let id: UUID
            let user_id: String
            let workout_type: String
            let workout_subtype: String?
            let title: String
            let started_at: String
            let ended_at: String
            let duration_seconds: Int
            let apple_health_id: String
            let calories_burned: Double?
        }
        if let id = try await savedID(for: health.id) { return id }
        let length = health.durationSeconds ?? 0
        let end = health.endedAt ?? health.startedAt.addingTimeInterval(TimeInterval(length))
        let new = New(
            id: UUID(), user_id: account.atlasId, workout_type: health.workoutType, workout_subtype: health.workoutSubtype,
            title: health.title, started_at: health.startedAt.formatted(.iso8601), ended_at: end.formatted(.iso8601),
            duration_seconds: length, apple_health_id: health.id.atlasId, calories_burned: health.caloriesBurned
        )
        do {
            try await client.from("workouts").insert(new).execute()
            return new.id
        } catch {
            // The Health import can save the same workout at this moment. One of the two wins.
            if let id = try await savedID(for: health.id) { return id }
            throw error
        }
    }

    /// Replaces the sets of a workout. The new ones are saved first, so a lost connection never leaves the
    /// workout without the sets it had. Trying again removes whatever an earlier try left.
    func replaceSets(of workout: UUID, with sets: [some Encodable]) async throws {
        let old: [Row] = try await client.from("workout_sets").select("id").eq("workout_id", value: workout).limit(1_000).execute().value
        if !sets.isEmpty { try await client.from("workout_sets").insert(sets).execute() }
        // The IDs travel in the address, which has a length limit.
        for start in stride(from: 0, to: old.count, by: 100) {
            try await client.from("workout_sets").delete()
                .in("id", values: old[start..<min(start + 100, old.count)].map(\.id))
                .execute()
        }
    }
}
