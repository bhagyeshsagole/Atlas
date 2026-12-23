import Foundation
import Supabase

enum AtlasEntityStore {
    /// Long ID lists make a URL that the server refuses, so lookups send them in groups.
    private static let batch = 100

    private struct ExerciseUsageRow: Decodable {
        let exercise_id: UUID
        let created_at: String?
    }

    private struct WorkoutRow: Decodable, Identifiable {
        let id: UUID
        let workout_type: String
        let workout_subtype: String?
        let title: String?
        let started_at: String
        let ended_at: String?
        let duration_seconds: Int?
        let workout_sets: [SetRow]
        let climbing_logs: [ClimbRow]
        let run_details: RunRow?
    }

    private struct SetRow: Decodable {
        struct Name: Decodable { let name: String }
        let exercise_id: UUID
        let set_number: Int?
        let weight_lb: Double?
        let weight_kg: Double?
        let reps: Int?
        let rpe: Double?
        let is_warmup: Bool?
        let is_each_hand: Bool?
        let exercises: Name?
    }

    private struct ClimbRow: Decodable {
        let grade_system: String
        let grade: String
        let attempts: Int
        let result: String
        let logged_at: String?
    }

    private struct RunRow: Decodable {
        let distance_km: Double
        let avg_pace_sec_per_km: Int?
        let avg_heart_rate: Int?
        let max_heart_rate: Int?
        let elevation_gain_m: Double?
    }

    private static func groups(_ ids: [UUID]) -> [[UUID]] {
        stride(from: 0, to: ids.count, by: batch).map { Array(ids[$0..<min($0 + batch, ids.count)]) }
    }

    static func fetchExercises(
        ids: [UUID]? = nil, in client: SupabaseClient = SupabaseService.shared.client
    ) async throws -> [ExerciseEntity] {
        var exercises: [Exercise] = []
        if let ids {
            for group in groups(ids) {
                exercises += try await client.from("exercises").select().in("id", values: group).execute().value
            }
        } else {
            // The row policy shows the default library and this account's own exercises.
            exercises = try await client.from("exercises").select().order("name", ascending: true).execute().value
        }

        // The most recent sets decide the order. Friends' sets are visible too, so the query names the owner.
        // The default library is there before sign-in, with nothing to rank.
        var usage: [ExerciseUsageRow] = []
        if let account = client.auth.currentUser?.id {
            usage = (try? await client
                .from("workout_sets")
                .select("exercise_id, created_at, workouts!inner(user_id)")
                .eq("workouts.user_id", value: account.atlasId)
                .order("created_at", ascending: false)
                .limit(1_000)
                .execute()
                .value) ?? []
        }
        let uses = Dictionary(grouping: usage, by: \.exercise_id)

        return exercises.map {
            ExerciseEntity(
                id: $0.id,
                name: $0.name,
                muscleGroup: $0.muscleGroupDisplay,
                category: $0.categoryDisplay,
                usageCount: uses[$0.id]?.count ?? 0,
                lastUsedAt: uses[$0.id]?.first?.created_at.flatMap(Timestamp.date)
            )
        }
    }

    /// One request for each group brings the sets, climbs and run of every workout. A failure is an error,
    /// because a workout without its details would be indexed as an empty one.
    static func fetchWorkouts(
        ids: [UUID]? = nil, since: Date? = nil, limit: Int = 20, in client: SupabaseClient = SupabaseService.shared.client
    ) async throws -> [WorkoutEntity] {
        guard let account = client.auth.currentUser?.id else { return [] }
        let query = {
            client.from("workouts").select("""
            id, workout_type, workout_subtype, title, started_at, ended_at, duration_seconds, \
            workout_sets(exercise_id, set_number, weight_lb, weight_kg, reps, rpe, is_warmup, is_each_hand, exercises(name)), \
            climbing_logs(grade_system, grade, attempts, result, logged_at), \
            run_details(distance_km, avg_pace_sec_per_km, avg_heart_rate, max_heart_rate, elevation_gain_m)
            """).eq("user_id", value: account.atlasId)
        }
        var rows: [WorkoutRow] = []
        if let ids {
            for group in groups(ids) {
                rows += try await query().in("id", values: group).order("started_at", ascending: false).execute().value
            }
        } else {
            rows = try await Pages.all(of: batch, upTo: limit) { first, last in
                var page = query()
                if let since { page = page.gte("started_at", value: since.formatted(.iso8601)) }
                return try await page
                    .order("started_at", ascending: false).order("id")
                    .range(from: first, to: last)
                    .execute().value
            }
        }
        return rows.compactMap(entity)
    }

    private static func entity(_ row: WorkoutRow) -> WorkoutEntity? {
        guard let startedAt = Timestamp.date(row.started_at) else { return nil }
        let workingSets = row.workout_sets.filter { $0.is_warmup != true }
        let byExercise = Dictionary(grouping: workingSets, by: \.exercise_id)

        // Walk the raw rows so exercises keep the order they were performed in.
        var seen = Set<UUID>()
        let details = row.workout_sets.compactMap { set -> WorkoutEntity.ExerciseDetail? in
            guard seen.insert(set.exercise_id).inserted, let name = set.exercises?.name else { return nil }
            let performed = byExercise[set.exercise_id, default: []]
                .sorted { ($0.set_number ?? 0) < ($1.set_number ?? 0) }
            return WorkoutEntity.ExerciseDetail(
                name: name,
                sets: performed.map { set in
                    let weight = loggedWeight(set)
                    return WorkoutEntity.SetDetail(weightLb: weight > 0 ? weight : nil, reps: set.reps, rpe: set.rpe)
                }
            )
        }
        let title = row.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return WorkoutEntity(
            id: row.id,
            title: title.flatMap { $0.isEmpty ? nil : $0 }
                ?? defaultWorkoutTitle(type: row.workout_type, subtype: row.workout_subtype),
            workoutType: displayLabel(for: row.workout_type, subtype: row.workout_subtype),
            date: startedAt,
            durationSeconds: row.duration_seconds
                ?? row.ended_at.flatMap(Timestamp.date).map { max(0, Int($0.timeIntervalSince(startedAt))) } ?? 0,
            exercises: details,
            totalSets: workingSets.count,
            totalVolumeLb: workingSets.reduce(0) { $0 + volumeWeight($1) * Double($1.reps ?? 0) },
            climbs: row.climbing_logs.sorted { ($0.logged_at ?? "") < ($1.logged_at ?? "") }.map {
                .init(grade: $0.grade, gradeSystem: $0.grade_system, attempts: $0.attempts, result: $0.result)
            },
            run: row.run_details.map {
                .init(distanceKm: $0.distance_km, avgPaceSecPerKm: $0.avg_pace_sec_per_km, avgHeartRate: $0.avg_heart_rate,
                      maxHeartRate: $0.max_heart_rate, elevationGainM: $0.elevation_gain_m)
            }
        )
    }

    static func fetchMeals(
        ids: [UUID]? = nil, since: Date? = nil, limit: Int = 20, in client: SupabaseClient = SupabaseService.shared.client
    ) async throws -> [MealEntity] {
        guard let account = client.auth.currentUser?.id else { return [] }
        let query = { client.from("food_logs").select().eq("user_id", value: account.atlasId) }
        var rows: [FoodLog] = []
        if let ids {
            for group in groups(ids) {
                rows += try await query().in("id", values: group).order("logged_at", ascending: false).execute().value
            }
        } else {
            var page = query()
            if let since { page = page.gte("logged_at", value: since.formatted(.iso8601)) }
            rows = try await page.order("logged_at", ascending: false).limit(limit).execute().value
        }

        return rows.compactMap { row in
            guard let date = row.loggedAtDate else { return nil }
            return MealEntity(
                id: row.id,
                description: row.description,
                mealType: row.mealTypeLabel,
                date: date,
                calories: row.calories ?? 0,
                proteinG: row.protein_g ?? 0,
                carbsG: row.carbs_g ?? 0,
                fatG: row.fat_g ?? 0,
                fiberG: row.fiber_g ?? 0
            )
        }
    }

    static func fuzzyExerciseMatches(_ entities: [ExerciseEntity], query: String) -> [ExerciseEntity] {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return rankedExercises(entities) }
        let queryTokens = Set(normalizedQuery.split(separator: " ").map(String.init))

        return entities.compactMap { entity -> (ExerciseEntity, Int)? in
            let name = normalize(entity.name)
            let nameTokens = Set(name.split(separator: " ").map(String.init))
            var score = 0
            if name == normalizedQuery { score += 10_000 }
            if name.hasPrefix(normalizedQuery) { score += 3_000 }
            if name.contains(normalizedQuery) { score += 2_000 }
            score += queryTokens.intersection(nameTokens).count * 600
            score += queryTokens.filter { token in nameTokens.contains(where: { $0.hasPrefix(token) }) }.count * 300
            guard score > 0 else { return nil }
            return (entity, score)
        }
        .sorted {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.0.usageCount != $1.0.usageCount { return $0.0.usageCount > $1.0.usageCount }
            return ($0.0.lastUsedAt ?? .distantPast) > ($1.0.lastUsedAt ?? .distantPast)
        }
        .map(\.0)
    }

    static func rankedExercises(_ entities: [ExerciseEntity]) -> [ExerciseEntity] {
        entities.sorted {
            if $0.usageCount != $1.usageCount { return $0.usageCount > $1.usageCount }
            if ($0.lastUsedAt ?? .distantPast) != ($1.lastUsedAt ?? .distantPast) {
                return ($0.lastUsedAt ?? .distantPast) > ($1.lastUsedAt ?? .distantPast)
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    static func textMatches(_ query: String, fields: [String]) -> Bool {
        let tokens = normalize(query).split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return true }
        let haystack = normalize(fields.joined(separator: " "))
        return tokens.allSatisfy(haystack.contains)
    }

    /// The weight as the user logged it. `is_each_hand` doubling belongs to volume math only —
    /// a 60 lb dumbbell in each hand reads back as "60 lb", not "120 lb".
    private static func loggedWeight(_ set: SetRow) -> Double {
        set.weight_lb ?? set.weight_kg.map(WeightConversion.lb(fromKg:)) ?? 0
    }

    private static func volumeWeight(_ set: SetRow) -> Double {
        let base = loggedWeight(set)
        return set.is_each_hand == true ? base * 2 : base
    }

    private static func normalize(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .joined(separator: " ")
    }

    private static func displayLabel(for type: String, subtype: String?) -> String {
        let base = defaultWorkoutTitle(type: type, subtype: nil)
        guard let subtype, !subtype.isEmpty, !["none", "no_tag", "untagged"].contains(subtype.lowercased()) else {
            return base
        }
        return "\(base) · \(defaultWorkoutTitle(type: type, subtype: subtype))"
    }

    private static func defaultWorkoutTitle(type: String, subtype: String?) -> String {
        if let subtype, !subtype.isEmpty, !["none", "no_tag", "untagged"].contains(subtype.lowercased()) {
            return subtype
                .split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
        }
        switch type.lowercased() {
        case "lift": return "Strength Training"
        case "run": return "Run"
        case "swim": return "Swim"
        case "cycle", "cycling": return "Cycling"
        case "climb": return "Climbing"
        case "walk": return "Walking"
        case "stretch": return "Stretching"
        case "yoga": return "Yoga"
        case "hiit": return "HIIT"
        default: return "Workout"
        }
    }
}
