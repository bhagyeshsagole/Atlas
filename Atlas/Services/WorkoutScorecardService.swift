import OSLog
import Foundation
import Supabase

// MARK: - Coaching Insights

struct CoachingInsight: Identifiable {
    let id = UUID()
    let exerciseName: String
    let trend: TrendKind
    let message: String
    let priority: Int   // higher = shown first; stagnant>regressing>progress>baseline

    enum TrendKind {
        case pr
        case progressing(deltaLb: Double, sessions: Int)
        case stagnant(sessions: Int, weightLb: Double)
        case regressing(deltaLb: Double, sessions: Int)
        case baseline
    }

    var icon: String {
        switch trend {
        case .pr:          return "trophy"
        case .progressing: return "chart.line.uptrend.xyaxis"
        case .stagnant:    return "equal"
        case .regressing:  return "chart.line.downtrend.xyaxis"
        case .baseline:    return "flag"
        }
    }

    var accentColor: String {
        switch trend {
        case .pr:          return "FFD60A"
        case .progressing: return "30D158"
        case .stagnant:    return "FF9F0A"
        case .regressing:  return "FF3B30"
        case .baseline:    return "636366"
        }
    }
}

// MARK: - Scorecard Models

struct MuscleScore: Identifiable, Codable {
    var id: String { group }
    let group: String      // e.g. "back", "biceps"
    let score: Double      // 1–10
    let note: String       // one-line reason
}

struct NextTarget: Identifiable, Codable {
    var id: String { exerciseName }
    let exerciseName: String
    let suggestion: String   // e.g. "Try 165 lb × 6" or "Stay at 75 lb, aim for 8 reps"
}

struct WorkoutScorecard: Identifiable, Codable {
    let id: UUID
    let workout_id: UUID
    let overall_score: Double
    let muscle_scores: [MuscleScore]
    let next_targets: [NextTarget]
}

// MARK: - WorkoutScorecardService

@MainActor
@Observable
final class WorkoutScorecardService {

    var scorecard: WorkoutScorecard? = nil
    var isCalculating = false
    var coachingInsights: [CoachingInsight] = []
    var isLoadingInsights = false

    private let supabase: SupabaseClient

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }

    // MARK: - Calculate & Save

    func calculate(for logger: WorkoutLoggerService, workoutId: UUID, userId: UUID) async {
        isCalculating = true
        defer { isCalculating = false }
        scorecard = nil

        // Gather history for every exercise with one workouts query + one sets query.
        let logged = logger.exercises.filter { !$0.sets.filter(\.hasData).isEmpty }
        let previousByExercise = await fetchPreviousBests(
            exerciseIds: logged.map(\.exercise.id), userId: userId
        )
        var muscleGroupMap: [String: [ExerciseResult]] = [:]  // group → [result]
        var nextTargets: [NextTarget] = []

        for loggedEx in logged {
            let prev = previousByExercise[loggedEx.exercise.id]
            let result = evaluate(loggedEx: loggedEx, previous: prev, prHits: logger.prHits)

            let group = loggedEx.exercise.muscle_group
            muscleGroupMap[group, default: []].append(result)

            // Next target suggestion (only for exercises that stalled or are near PR)
            if let target = nextTargetSuggestion(for: loggedEx, result: result, prefs: nil) {
                nextTargets.append(target)
            }
        }

        // Aggregate per muscle group
        var muscleScores: [MuscleScore] = []
        for (group, results) in muscleGroupMap {
            let avgScore = results.map(\.score).reduce(0, +) / Double(results.count)
            let roundedScore = (avgScore * 2).rounded() / 2   // round to nearest 0.5
            let note = results.map(\.note).first ?? ""
            let display = group.split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
            muscleScores.append(MuscleScore(group: display, score: roundedScore, note: note))
        }
        muscleScores.sort { $0.score > $1.score }

        // Overall score
        let overallRaw = muscleScores.isEmpty ? 7.0
            : muscleScores.map(\.score).reduce(0, +) / Double(muscleScores.count)
        let overall = (overallRaw * 2).rounded() / 2

        // Limit next targets to top 3 (prioritise stalled/close-to-PR exercises)
        let topTargets = Array(nextTargets.prefix(3))

        // Persist to Supabase
        let card = WorkoutScorecard(
            id: UUID(),
            workout_id: workoutId,
            overall_score: overall,
            muscle_scores: muscleScores,
            next_targets: topTargets
        )
        await save(card: card, userId: userId)
        scorecard = card
    }

    // MARK: - Fetch existing scorecard

    func fetch(workoutId: UUID) async -> WorkoutScorecard? {
        struct Row: Decodable {
            let id: UUID
            let workout_id: UUID
            let overall_score: Double
            let muscle_scores: [MuscleScore]
            let next_targets: [NextTarget]
        }
        let rows: [Row]? = try? await supabase
            .from("workout_scorecards")
            .select("id, workout_id, overall_score, muscle_scores, next_targets")
            .eq("workout_id", value: workoutId.uuidString)
            .limit(1)
            .execute()
            .value
        guard let r = rows?.first else { return nil }
        return WorkoutScorecard(
            id: r.id,
            workout_id: r.workout_id,
            overall_score: r.overall_score,
            muscle_scores: r.muscle_scores,
            next_targets: r.next_targets
        )
    }

    // MARK: - Scoring helpers

    private struct ExerciseResult {
        let score: Double
        let note: String
    }

    private func evaluate(
        loggedEx: LoggedExercise,
        previous: PreviousBests?,
        prHits: [UUID: Double]
    ) -> ExerciseResult {
        let workingSets = loggedEx.sets.filter { $0.hasData && !$0.isWarmup }
        guard !workingSets.isEmpty else { return ExerciseResult(score: 7, note: "No working sets recorded") }

        // PR hit?
        if prHits[loggedEx.exercise.id] != nil {
            return ExerciseResult(score: 10, note: "A new best in weight or reps")
        }

        guard let prev = previous else {
            return ExerciseResult(score: 7, note: "First session, so this is your starting point")
        }

        let sessionBestWeight = workingSets.compactMap(\.weightLb).max() ?? 0
        let sessionAvgReps    = Double(workingSets.compactMap(\.reps).reduce(0, +)) / Double(workingSets.count)

        let weightDiff = sessionBestWeight - prev.bestWeightLb
        let repsDiff   = sessionAvgReps - prev.avgReps

        switch (weightDiff, repsDiff) {
        case let (w, r) where w >= 0 && r >= 0:
            return ExerciseResult(score: 9, note: "At or above last time in every set")
        case let (w, r) where w >= 0 && r >= -1:
            return ExerciseResult(score: 8, note: "Same weight, about the same reps")
        case let (w, r) where w >= 0 && r < -1:
            return ExerciseResult(score: 7, note: "Same weight, \(Int(-r.rounded())) fewer reps on average")
        case let (w, _) where w < 0 && w >= -5:
            return ExerciseResult(score: 6, note: "A little lighter than last time")
        default:
            return ExerciseResult(score: 5, note: "Clearly less weight or fewer reps than last time")
        }
    }

    private func nextTargetSuggestion(
        for loggedEx: LoggedExercise,
        result: ExerciseResult,
        prefs: UserPreferences?
    ) -> NextTarget? {
        let workingSets = loggedEx.sets.filter { $0.hasData && !$0.isWarmup }
        guard !workingSets.isEmpty else { return nil }

        let bestWeight = workingSets.compactMap(\.weightLb).max() ?? 0
        let avgReps    = workingSets.compactMap(\.reps).map(Double.init).reduce(0, +) / Double(workingSets.count)
        let repStr     = Int(avgReps.rounded())

        let suggestion: String
        switch result.score {
        case 9...:
            // Near PR or matched — suggest a small weight jump
            let nextWeight = (bestWeight + 5).rounded()
            suggestion = "Try \(Int(nextWeight)) lb × \(repStr)"
        case 7..<9:
            // Stalled — stay at weight, target more reps
            suggestion = "Stay at \(Int(bestWeight)) lb, aim for \(repStr + 1) reps"
        case ..<7:
            // Dropped — recover to previous best
            suggestion = "Focus on returning to \(Int(bestWeight)) lb × \(repStr)"
        default:
            return nil
        }

        return NextTarget(exerciseName: loggedEx.exercise.name, suggestion: suggestion)
    }

    // MARK: - Coaching Insights

    func fetchCoachingInsights(for logger: WorkoutLoggerService, userId: UUID) async {
        isLoadingInsights = true
        defer { isLoadingInsights = false }

        var insights: [CoachingInsight] = []
        let history = await fetchRecentSessions(
            exerciseIds: logger.exercises.map(\.exercise.id), userId: userId, limit: 6
        )

        for loggedEx in logger.exercises {
            let workingSets = loggedEx.sets.filter { $0.hasData && !$0.isWarmup }
            guard !workingSets.isEmpty else { continue }

            guard let insight = await analyzeExerciseTrend(
                loggedEx: loggedEx,
                prHits: logger.prHits,
                sessions: history[loggedEx.exercise.id] ?? []
            ) else { continue }
            insights.append(insight)
        }

        coachingInsights = insights.sorted { $0.priority > $1.priority }
    }

    private func analyzeExerciseTrend(
        loggedEx: LoggedExercise,
        prHits: [UUID: Double],
        sessions: [SessionPerf]
    ) async -> CoachingInsight? {
        let name = loggedEx.exercise.name

        // PR this session — celebrate
        if let prWeight = prHits[loggedEx.exercise.id] {
            return CoachingInsight(
                exerciseName: name,
                trend: .pr,
                message: "A new record at \(UserPreferences.shared.displayWeight(prWeight)). Stay at this weight for 2 or 3 sessions before you add more.",
                priority: 5
            )
        }

        let weights = sessions.map(\.bestWeightLb)

        // Not enough history — baseline note
        if weights.count < 2 {
            let workingSets = loggedEx.sets.filter { $0.hasData && !$0.isWarmup }
            let bestLb = workingSets.compactMap(\.weightLb).max() ?? 0
            let avgReps = workingSets.compactMap(\.reps).map(Double.init).reduce(0, +) / max(1, Double(workingSets.count))
            guard bestLb > 0 else { return nil }
            return CoachingInsight(
                exerciseName: name,
                trend: .baseline,
                message: "Your starting point is \(UserPreferences.shared.displayWeight(bestLb)) × \(Int(avgReps.rounded())). Get the movement right before you add weight.",
                priority: 0
            )
        }

        // Stagnation: how many consecutive sessions within 2.5 lb of the most recent?
        let stagnantStreak = countStagnantStreak(weights: weights, threshold: 2.5)
        if stagnantStreak >= 3 {
            let stuck = weights[0]
            if stagnantStreak >= 5 {
                let deload = Int((stuck * 0.875 / 2.5).rounded() * 2.5)
                return CoachingInsight(
                    exerciseName: name,
                    trend: .stagnant(sessions: stagnantStreak, weightLb: stuck),
                    message: "\(UserPreferences.shared.displayWeight(stuck)) for \(stagnantStreak) sessions in a row. Go down to about \(UserPreferences.shared.displayWeight(Double(deload))) for 10 to 12 reps and build up again.",
                    priority: 10
                )
            } else {
                return CoachingInsight(
                    exerciseName: name,
                    trend: .stagnant(sessions: stagnantStreak, weightLb: stuck),
                    message: "\(stagnantStreak) sessions at \(UserPreferences.shared.displayWeight(stuck)). Add 1 or 2 reps to each set before you add weight, or take 10% off and build up again.",
                    priority: 8
                )
            }
        }

        // Regression: most recent best < a session 2–3 back by more than 5 lb
        if weights.count >= 3 {
            let recent = weights[0]
            let reference = weights[min(2, weights.count - 1)]
            let drop = reference - recent
            if drop > 5 {
                return CoachingInsight(
                    exerciseName: name,
                    trend: .regressing(deltaLb: drop, sessions: min(3, weights.count)),
                    message: "\(name) is down \(UserPreferences.shared.displayWeight(drop)) over the last \(min(3, weights.count)) sessions. A lighter session, sleep and enough protein usually help.",
                    priority: 9
                )
            }
        }

        // Progression: weight is up vs the oldest recorded session
        if weights.count >= 2 {
            let gain = weights[0] - weights[weights.count - 1]
            if gain > 5 {
                return CoachingInsight(
                    exerciseName: name,
                    trend: .progressing(deltaLb: gain, sessions: weights.count),
                    message: "\(name) is up \(UserPreferences.shared.displayWeight(gain)) over \(weights.count) sessions. Keep doing what you do.",
                    priority: 2
                )
            }
        }

        return nil
    }

    private func countStagnantStreak(weights: [Double], threshold: Double) -> Int {
        guard let base = weights.first else { return 0 }
        return weights.prefix(while: { abs($0 - base) <= threshold }).count
    }

    private struct SessionPerf {
        let bestWeightLb: Double
    }

    private func fetchRecentSessions(exerciseId: UUID, userId: UUID, limit: Int) async -> [SessionPerf] {
        struct SetRow: Decodable {
            let weight_lb: Double?
            let weight_kg: Double?
            let is_warmup: Bool?
        }
        struct WorkoutRow: Decodable { let id: UUID }

        do {
            let workouts: [WorkoutRow] = try await supabase
                .from("workouts")
                .select("id")
                .eq("user_id", value: userId.atlasId)
                .order("started_at", ascending: false)
                .limit(limit * 3)   // over-fetch since not every workout has this exercise
                .execute()
                .value

            var results: [SessionPerf] = []
            for workout in workouts {
                guard results.count < limit else { break }
                let sets: [SetRow] = (try? await supabase
                    .from("workout_sets")
                    .select("weight_lb, weight_kg, is_warmup")
                    .eq("workout_id", value: workout.id.uuidString)
                    .eq("exercise_id", value: exerciseId.uuidString)
                    .execute()
                    .value) ?? []

                let working = sets.filter { !($0.is_warmup ?? false) }
                guard !working.isEmpty else { continue }

                let weights: [Double] = working.compactMap { s in
                    if let lb = s.weight_lb { return lb }
                    if let kg = s.weight_kg { return WeightConversion.lb(fromKg: kg) }
                    return nil
                }
                guard let best = weights.max(), best > 0 else { continue }
                results.append(SessionPerf(bestWeightLb: best))
            }
            return results
        } catch {
            return []
        }
    }

    private func fetchRecentSessions(exerciseIds: [UUID], userId: UUID, limit: Int) async -> [UUID: [SessionPerf]] {
        guard !exerciseIds.isEmpty else { return [:] }
        struct WorkoutRow: Decodable { let id: UUID }
        struct SetRow: Decodable {
            let workout_id: UUID
            let exercise_id: UUID
            let weight_lb: Double?
            let weight_kg: Double?
            let is_warmup: Bool?
        }
        do {
            let workouts: [WorkoutRow] = try await supabase.from("workouts")
                .select("id").eq("user_id", value: userId.atlasId)
                .order("started_at", ascending: false).limit(limit * 3).execute().value
            let workoutIds = workouts.map(\.id)
            guard !workoutIds.isEmpty else { return [:] }
            let rows: [SetRow] = try await supabase.from("workout_sets")
                .select("workout_id, exercise_id, weight_lb, weight_kg, is_warmup")
                .in("workout_id", values: workoutIds).in("exercise_id", values: exerciseIds)
                .execute().value
            let grouped = Dictionary(grouping: rows, by: \.exercise_id)
            var result: [UUID: [SessionPerf]] = [:]
            for exerciseId in exerciseIds {
                let byWorkout = Dictionary(grouping: grouped[exerciseId] ?? [], by: \.workout_id)
                result[exerciseId] = workoutIds.compactMap { workoutId in
                    let weights = (byWorkout[workoutId] ?? [])
                        .filter { !($0.is_warmup ?? false) }
                        .compactMap { $0.weight_lb ?? $0.weight_kg.map(WeightConversion.lb(fromKg:)) }
                    return weights.max().map(SessionPerf.init(bestWeightLb:))
                }.prefix(limit).map { $0 }
            }
            return result
        } catch { return [:] }
    }

    // MARK: - Previous bests fetch

    private struct PreviousBests {
        let bestWeightLb: Double
        let avgReps: Double
    }

    private func fetchPreviousBests(exerciseId: UUID, userId: UUID) async -> PreviousBests? {
        struct SetRow: Decodable {
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
            let is_warmup: Bool?
        }
        struct WorkoutRow: Decodable { let id: UUID; let started_at: String }

        let userIdStr = userId.atlasId

        // Find the most recent workout containing this exercise (excluding today)
        let todayStr = Calendar.current.startOfDay(for: Date()).formatted(.iso8601)

        do {
            let workouts: [WorkoutRow] = try await supabase
                .from("workouts")
                .select("id, started_at")
                .eq("user_id", value: userIdStr)
                .lt("started_at", value: todayStr)
                .order("started_at", ascending: false)
                .limit(20)
                .execute()
                .value

            for workout in workouts {
                let sets: [SetRow] = (try? await supabase
                    .from("workout_sets")
                    .select("weight_lb, weight_kg, reps, is_warmup")
                    .eq("workout_id", value: workout.id.uuidString)
                    .eq("exercise_id", value: exerciseId.uuidString)
                    .execute()
                    .value) ?? []

                let workingSets = sets.filter { !($0.is_warmup ?? false) }
                guard !workingSets.isEmpty else { continue }

                let weights: [Double] = workingSets.compactMap { s -> Double? in
                    if let lb = s.weight_lb { return lb }
                    if let kg = s.weight_kg { return WeightConversion.lb(fromKg: kg) }
                    return nil
                }
                let reps = workingSets.compactMap(\.reps).map(Double.init)
                guard !weights.isEmpty, !reps.isEmpty else { continue }

                return PreviousBests(
                    bestWeightLb: weights.max() ?? 0,
                    avgReps: reps.reduce(0, +) / Double(reps.count)
                )
            }
        } catch {
            AppLogger.workout.error("[Scorecard] fetchPreviousBests failed: \(error)")
        }
        return nil
    }

    private func fetchPreviousBests(exerciseIds: [UUID], userId: UUID) async -> [UUID: PreviousBests] {
        guard !exerciseIds.isEmpty else { return [:] }
        struct WorkoutRow: Decodable { let id: UUID }
        struct SetRow: Decodable {
            let workout_id: UUID
            let exercise_id: UUID
            let weight_lb: Double?
            let weight_kg: Double?
            let reps: Int?
            let is_warmup: Bool?
        }
        do {
            let workouts: [WorkoutRow] = try await supabase.from("workouts")
                .select("id").eq("user_id", value: userId.atlasId)
                .order("started_at", ascending: false).limit(20).execute().value
            let workoutIds = workouts.map(\.id)
            guard !workoutIds.isEmpty else { return [:] }
            let rows: [SetRow] = try await supabase.from("workout_sets")
                .select("workout_id, exercise_id, weight_lb, weight_kg, reps, is_warmup")
                .in("workout_id", values: workoutIds).in("exercise_id", values: exerciseIds)
                .execute().value
            let grouped = Dictionary(grouping: rows, by: \.exercise_id)
            var result: [UUID: PreviousBests] = [:]
            for exerciseId in exerciseIds {
                let byWorkout = Dictionary(grouping: grouped[exerciseId] ?? [], by: \.workout_id)
                for workoutId in workoutIds {
                    let working = (byWorkout[workoutId] ?? []).filter { !($0.is_warmup ?? false) }
                    let weights = working.compactMap { $0.weight_lb ?? $0.weight_kg.map(WeightConversion.lb(fromKg:)) }
                    let reps = working.compactMap(\.reps).map(Double.init)
                    if let best = weights.max(), !reps.isEmpty {
                        result[exerciseId] = PreviousBests(bestWeightLb: best, avgReps: reps.reduce(0, +) / Double(reps.count))
                        break
                    }
                }
            }
            return result
        } catch { return [:] }
    }

    // MARK: - Persist

    private func save(card: WorkoutScorecard, userId: UUID) async {
        struct Row: Encodable {
            let id: UUID
            let user_id: String
            let workout_id: UUID
            let overall_score: Double
            let muscle_scores: [MuscleScore]
            let next_targets: [NextTarget]
        }
        let row = Row(
            id: card.id,
            user_id: userId.atlasId,
            workout_id: card.workout_id,
            overall_score: card.overall_score,
            muscle_scores: card.muscle_scores,
            next_targets: card.next_targets
        )
        _ = try? await supabase
            .from("workout_scorecards")
            .upsert(row, onConflict: "workout_id")
            .execute()
    }
}
