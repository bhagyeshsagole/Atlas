import CryptoKit
import Foundation
import Supabase

/// Saves what a friend shared as the athlete's own, and builds what the athlete sends.
///
/// A saved item gets an ID made from the share and the account. Saving again after a failure or a double
/// tap then writes the same rows. The share's own ID can't be used, because the sender chooses it and
/// could name one of the athlete's existing workouts.
struct SharedItems {
    let account: UUID
    let client: SupabaseClient

    private var library: ExerciseLibrary { ExerciseLibrary(account: account, client: client) }

    static func id(_ share: String, _ account: UUID, _ part: String = "") -> UUID {
        var bytes = Array(SHA256.hash(data: Data("\(share.lowercased())|\(account.atlasId)|\(part)".utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0F | 0x80
        bytes[8] = bytes[8] & 0x3F | 0x80
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }

    // MARK: - Receive

    @discardableResult
    func save(_ workout: WorkoutSharePayload, from share: String, now: Date = .now) async throws -> UUID {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let workout_type: String
            let title: String?
            let started_at: String
            let duration_seconds: Int?
        }
        struct SetRow: Encodable {
            let id: UUID
            let workout_id: UUID
            let exercise_id: UUID
            let set_number: Int
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
            let is_warmup: Bool
            let is_each_hand: Bool
            var created_at = Date.distantPast
        }
        let id = Self.id(share, account)
        let named = workout.exercises.filter { !$0.name.trimmed.isEmpty && !$0.sets.isEmpty }
        let exercises = try await library.ids(for: named.map { .init(name: $0.name, muscle: $0.muscle_group) })
        var sets = named.enumerated().flatMap { index, exercise in
            exercise.sets.enumerated().map { number, set in
                SetRow(
                    id: Self.id(share, account, "\(index)-\(number)"), workout_id: id, exercise_id: exercises[index],
                    set_number: number + 1, weight_lb: set.weight_lb ?? set.weight_kg.map(WeightConversion.lb(fromKg:)),
                    weight_kg: set.weight_kg ?? set.weight_lb.map(WeightConversion.kg(fromLb:)), reps: set.reps,
                    is_warmup: set.is_warmup, is_each_hand: set.is_each_hand
                )
            }
        }
        for position in sets.indices { sets[position].created_at = SetTime.at(position, from: now) }
        try await client.from("workouts").upsert(Row(
            id: id, user_id: account.atlasId, workout_type: workout.workout_type, title: workout.title,
            started_at: (Timestamp.date(workout.started_at) ?? now).formatted(.iso8601),
            duration_seconds: workout.duration_seconds.map { max(0, $0) }
        ), onConflict: "id").execute()
        // The athlete can remove a set between two tries.
        try await client.from("workout_sets").delete().eq("workout_id", value: id).execute()
        if !sets.isEmpty { try await client.from("workout_sets").upsert(sets, onConflict: "id").execute() }
        return id
    }

    @discardableResult
    func save(_ template: TemplateSharePayload, from share: String) async throws -> UUID {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let name: String
            let workout_type: String
        }
        let id = Self.id(share, account)
        let named = template.exercises.filter { !$0.exercise_name.trimmed.isEmpty }
        let exercises = try await library.ids(for: named.map { .init(name: $0.exercise_name, muscle: $0.muscle_group, category: $0.category) })
        try await client.from("workout_templates").upsert(
            Row(id: id, user_id: account.atlasId, name: template.name, workout_type: template.workout_type), onConflict: "id"
        ).execute()
        try await client.from("template_exercises").delete().eq("template_id", value: id).execute()
        let rows = named.enumerated().map { index, exercise in
            TemplateExercise(id: Self.id(share, account, "\(index)"), template_id: id, exercise_id: exercises[index],
                             display_order: index + 1, default_sets: max(1, exercise.default_sets))
        }
        if !rows.isEmpty { try await client.from("template_exercises").upsert(rows, onConflict: "id").execute() }
        return id
    }

    // MARK: - Send

    /// Nil when the account has no such workout. Exercises keep the order in which they were done.
    func workout(_ id: UUID) async throws -> WorkoutSharePayload? {
        guard let detail = try await WorkoutDetails(account: account, client: client).workout(id) else { return nil }
        return WorkoutSharePayload(
            title: detail.title, workout_type: detail.workout_type, started_at: detail.started_at,
            duration_seconds: detail.duration_seconds,
            exercises: detail.exercises.map { exercise in
                .init(name: exercise.name, muscle_group: exercise.muscle, sets: exercise.sets.map {
                    .init(set_number: $0.set_number, weight_lb: $0.weight_lb, weight_kg: $0.weight_kg, reps: $0.reps,
                          is_warmup: $0.is_warmup ?? false, is_each_hand: $0.is_each_hand ?? false)
                })
            }
        )
    }
}

extension TemplateSharePayload {
    init(_ detail: TemplateDetail) {
        self.init(
            name: detail.template.name, workout_type: detail.template.workout_type,
            exercises: detail.exercises.map {
                .init(exercise_name: $0.exercise.name, muscle_group: $0.exercise.muscle_group,
                      category: $0.exercise.category, default_sets: $0.templateExercise.default_sets)
            }
        )
    }
}
