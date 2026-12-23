import Foundation
import Supabase

/// Reads one account's sets of one exercise. The row policies also show the sets of friends and coached
/// athletes, so every query names the owner.
struct SetHistory {
    let account: UUID
    let client: SupabaseClient

    struct Entry: Decodable, Identifiable {
        struct Workout: Decodable {
            let title: String?
            let workout_type: String
            let workout_subtype: String?
            let started_at: String
        }

        let id: UUID
        let workout_id: UUID
        let exercise_id: UUID
        let set_number: Int
        let weight_lb: Double?
        let weight_kg: Double?
        let reps: Int?
        let is_each_hand: Bool?
        let is_warmup: Bool?
        let workouts: Workout

        var pounds: Double? { weight_lb ?? weight_kg.map(WeightConversion.lb(fromKg:)) }
    }

    /// One workout's sets of one exercise.
    struct Session: Identifiable {
        let id: UUID
        let startedAt: Date
        let sets: [Entry]

        var working: [Entry] { sets.filter { $0.is_warmup != true } }

        /// The heaviest working set with reps. More reps decide between equal weights.
        var top: (pounds: Double, reps: Int)? {
            working.compactMap { set in set.reps.map { (pounds: set.pounds ?? 0, reps: $0) } }
                .max { ($0.pounds, $0.reps) < ($1.pounds, $1.reps) }
        }
    }

    private func sets(of exercise: UUID, in time: DateInterval?) -> PostgrestFilterBuilder {
        let query = all()
            .eq("exercise_id", value: exercise)
        guard let time else { return query }
        return query
            .gte("workouts.started_at", value: time.start.formatted(.iso8601))
            .lt("workouts.started_at", value: time.end.formatted(.iso8601))
    }

    private func all() -> PostgrestFilterBuilder {
        client.from("workout_sets")
            .select("""
            id, workout_id, exercise_id, set_number, weight_lb, weight_kg, reps, is_each_hand, is_warmup, \
            workouts!inner(title, workout_type, workout_subtype, started_at)
            """)
            .eq("workouts.user_id", value: account.atlasId)
    }

    /// The most recent sessions of each exercise, newest first. An exercise without any has an empty list.
    func sessions(of exercises: [UUID], limit: Int = 5, page: Int = 1_000) async throws -> [UUID: [Session]] {
        guard !exercises.isEmpty else { return [:] }
        func load(_ ids: [UUID], _ rows: Int) async throws -> [Entry] {
            try await all()
                .in("exercise_id", values: ids)
                .order("workouts(started_at)", ascending: false).order("set_number").order("id")
                .limit(rows)
                .execute().value
        }
        let found = try await load(exercises, page)
        var rows = Dictionary(grouping: found, by: \.exercise_id)
        if found.count == page {
            // Exercises trained often can fill the page and cut off the others, which then need their own request.
            // One session more than the limit shows that the ones before it are complete.
            for id in Set(exercises) where Set((rows[id] ?? []).map(\.workout_id)).count <= limit {
                rows[id] = try await load([id], 1_000)
            }
        }
        return Dictionary(uniqueKeysWithValues: Set(exercises).map { exercise in
            let byWorkout = Dictionary(grouping: rows[exercise] ?? [], by: \.workout_id)
            let sessions = byWorkout.compactMap { id, sets in
                Timestamp.date(sets[0].workouts.started_at).map {
                    Session(id: id, startedAt: $0, sets: sets.sorted { $0.set_number < $1.set_number })
                }
            }
            return (exercise, Array(sessions.sorted { $0.startedAt > $1.startedAt }.prefix(limit)))
        })
    }

    /// The last working set of the most recent session.
    func latest(of exercise: UUID, in time: DateInterval? = nil) async throws -> Entry? {
        let found: [Entry] = try await sets(of: exercise, in: time)
            .not("is_warmup", operator: .is, value: true)
            .order("workouts(started_at)", ascending: false)
            .order("set_number", ascending: false)
            .limit(1)
            .execute()
            .value
        return found.first
    }

    /// The heaviest set. More reps decide between equal weights.
    func heaviest(of exercise: UUID, in time: DateInterval? = nil, besides workout: UUID? = nil,
                  includingWarmups: Bool = false) async throws -> Entry? {
        var best: Entry?
        // An older row can hold only one of the two units, so each column gives its own heaviest set.
        for column in ["weight_lb", "weight_kg"] {
            var query = sets(of: exercise, in: time).gt(column, value: 0)
            if !includingWarmups { query = query.not("is_warmup", operator: .is, value: true) }
            if let workout { query = query.neq("workout_id", value: workout) }
            let found: [Entry] = try await query
                .order(column, ascending: false)
                .order("reps", ascending: false, nullsFirst: false)
                .limit(1)
                .execute()
                .value
            guard let next = found.first else { continue }
            let rank = { (entry: Entry) in (entry.pounds ?? 0, entry.reps ?? 0) }
            if best.map({ rank($0) < rank(next) }) ?? true { best = next }
        }
        return best
    }

    /// Every working set of the exercise in one workout.
    func session(_ workout: UUID, of exercise: UUID) async throws -> [Entry] {
        try await sets(of: exercise, in: nil)
            .eq("workout_id", value: workout)
            .not("is_warmup", operator: .is, value: true)
            .order("set_number", ascending: true)
            .execute()
            .value
    }
}

/// What the last three sessions of an exercise suggest for the next one.
enum LoadAdvice: Equatable {
    /// The same weight three times with few reps, and no more than the time before.
    case lighter(pounds: Double)
    /// The weight went up. `from` is the last top weight, to which the athlete's own step is added.
    case heavier(from: Double)

    init?(_ sessions: [SetHistory.Session]) {
        let tops = sessions.prefix(3).compactMap(\.top)
        guard tops.count == 3 else { return nil }
        let (last, before, first) = (tops[0], tops[1], tops[2])
        if last.pounds == before.pounds, before.pounds == first.pounds, last.reps <= 5, last.reps <= before.reps {
            self = .lighter(pounds: (last.pounds * 0.9).rounded())
        } else if last.pounds > before.pounds, before.pounds >= first.pounds {
            self = .heavier(from: last.pounds)
        } else {
            return nil
        }
    }
}

/// Every set of one save would get the same `created_at`, and nothing else stores the order of the exercises.
/// A millisecond between them keeps the order, also after a set is edited.
enum SetTime {
    static func at(_ position: Int, from start: Date) -> Date { start.addingTimeInterval(Double(position) / 1_000) }
}
