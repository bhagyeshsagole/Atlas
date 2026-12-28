import Foundation
import HealthKit
import OSLog
import Supabase

/// Exercises, muscle groups and lifting goals.
extension ProgressViewModel {
    // MARK: - Strength Detail

    func weightInPreferredUnit(fromLb lb: Double) -> Double {
        if UserPreferences.shared.weightUnit == "kg" {
            return WeightConversion.kg(fromLb: lb)
        }
        return lb
    }

    func lbFromPreferredUnit(_ value: Double) -> Double {
        if UserPreferences.shared.weightUnit == "kg" {
            return WeightConversion.lb(fromKg: value)
        }
        return value
    }

    func roundToNearestFive(_ value: Double) -> Double {
        (value / 5.0).rounded() * 5.0
    }

    func nextMultipleOfFive(above value: Double) -> Double {
        (floor(value / 5.0) + 1) * 5.0
    }

    func autoPredictedTargetWeightLb(bestWeightLb: Double, startWeightLb: Double) -> Double {
        let minimumTargetLb = startWeightLb + 1
        let rawTargetLb = max(bestWeightLb * 1.2, minimumTargetLb)

        let rawTargetDisplay = weightInPreferredUnit(fromLb: rawTargetLb)
        let startDisplay = weightInPreferredUnit(fromLb: startWeightLb)

        var roundedDisplay = roundToNearestFive(rawTargetDisplay)
        if roundedDisplay <= startDisplay {
            roundedDisplay = nextMultipleOfFive(above: startDisplay)
        }
        if roundedDisplay <= 0 {
            roundedDisplay = 5
        }

        return lbFromPreferredUnit(roundedDisplay)
    }

    func exerciseProgress(for category: ProgressCategory) -> [ExerciseProgressItem] {
        guard category == .weightTraining else { return [] }

        // `atlasWorkoutIds` holds the workouts that have sets.
        // (HK workouts with context are stored in Supabase under a different UUID than the HK UUID.)
        guard !atlasWorkoutIds.isEmpty else { return [] }

        let setsForCategory = sets.filter { atlasWorkoutIds.contains($0.workout_id) }
        var grouped: [UUID: [ProgressSetRow]] = [:]
        for set in setsForCategory {
            grouped[set.exercise_id, default: []].append(set)
        }

        let fourWeeksAgo = calendar.date(byAdding: .day, value: -28, to: Date()) ?? Date()

        let items: [ExerciseProgressItem] = grouped.compactMap { exerciseId, exerciseSets in
            guard let exercise = exercisesById[exerciseId] else { return nil }
            let weighted = exerciseSets.compactMap { set -> (set: ProgressSetRow, weightLb: Double)? in
                guard let weight = weightLb(for: set) else { return nil }
                return (set, weight)
            }
            guard !weighted.isEmpty else { return nil }

            let sortedByTime = weighted.sorted {
                workoutDate(forWorkoutId: $0.set.workout_id) ?? .distantPast < workoutDate(forWorkoutId: $1.set.workout_id) ?? .distantPast
            }

            guard let first = sortedByTime.first,
                  let best = weighted.max(by: { $0.weightLb < $1.weightLb }) else { return nil }

            let goal = goalsByExerciseId[exerciseId]
            let startLb = goal?.starting_weight_lb ?? first.weightLb
            let targetLb: Double
            if let explicitGoalLb = goal?.target_weight_lb {
                // Manual goals should be preserved exactly as entered by the user.
                targetLb = explicitGoalLb
            } else {
                // Auto-suggested goals should be clean multiples of 5 in the active unit.
                targetLb = autoPredictedTargetWeightLb(bestWeightLb: best.weightLb, startWeightLb: startLb)
            }
            let totalRange = targetLb - startLb
            let progress: Double
            if totalRange <= 0 {
                // Tolerance absorbs display-unit round-trip rounding (see WeightConversion)
                // so a genuinely-met goal logged in kg doesn't show as incomplete.
                progress = best.weightLb >= targetLb - WeightConversion.prToleranceLb ? 1.0 : 0.0
            } else {
                progress = Double(best.weightLb - startLb) / Double(totalRange)
            }

            let lastDate = weighted
                .compactMap { workoutDate(forWorkoutId: $0.set.workout_id) }
                .max()

            let recent = weighted.filter { row in
                guard let d = workoutDate(forWorkoutId: row.set.workout_id) else { return false }
                return d >= fourWeeksAgo
            }
            let trend = exerciseTrend(from: recent)

            return ExerciseProgressItem(
                id: exerciseId,
                name: exercise.name,
                currentWeightLb: best.weightLb,
                startWeightLb: startLb,
                targetWeightLb: targetLb,
                progressFraction: min(max(progress, 0), 1),
                lastHitDate: lastDate,
                trend: trend
            )
        }

        return items.sorted { $0.progressFraction > $1.progressFraction }
    }

    // MARK: - Weight Training Drill-Down

    /// Normalises a raw muscle_group value: merges leg-related groups into "Legs"
    func normalisedMuscleGroup(_ raw: String) -> String {
        let lower = raw.lowercased().trimmingCharacters(in: .whitespaces)
        if lower.isEmpty { return "Other" }
        let legGroups: Set<String> = ["quads", "quadriceps", "hamstrings", "hamstring", "calves", "calf", "glutes", "glute"]
        if legGroups.contains(lower) { return "Legs" }
        // Capitalise first letter for consistent display
        return raw.prefix(1).uppercased() + raw.dropFirst()
    }

    /// Returns muscle groups that have at least one logged exercise, with exercise count
    func muscleGroups() -> [(name: String, exerciseCount: Int)] {
        let exercisesWithSets = Set(sets.filter { atlasWorkoutIds.contains($0.workout_id) }.map(\.exercise_id))
        var groupCounts: [String: Set<UUID>] = [:]
        for exerciseId in exercisesWithSets {
            guard let ex = exercisesById[exerciseId] else { continue }
            let group = normalisedMuscleGroup(ex.muscle_group)
            groupCounts[group, default: []].insert(exerciseId)
        }
        return groupCounts
            .map { (name: $0.key, exerciseCount: $0.value.count) }
            .sorted { $0.exerciseCount > $1.exerciseCount }
    }

    /// Every logged set in the period, warmups too, for the groups above. Most sets first.
    func setsByMuscleGroup(in days: DateInterval) -> [(name: String, sets: Int)] {
        let groups = sets.compactMap { set -> String? in
            guard let date = workoutDate(forWorkoutId: set.workout_id), days.covers(date) else { return nil }
            return exercisesById[set.exercise_id].map { normalisedMuscleGroup($0.muscle_group) }
        }
        return Dictionary(grouping: groups) { $0 }.map { (name: $0.key, sets: $0.value.count) }
            .sorted { ($1.sets, $0.name) < ($0.sets, $1.name) }
    }

    /// Returns all ExerciseProgressItem filtered to a (normalised) muscle group
    func exercises(forMuscleGroup group: String) -> [ExerciseProgressItem] {
        exerciseProgress(for: .weightTraining).filter { item in
            guard let ex = exercisesById[item.id] else { return false }
            return normalisedMuscleGroup(ex.muscle_group) == group
        }
    }

    func exerciseProgressItem(exerciseId: UUID) -> ExerciseProgressItem? {
        exerciseProgress(for: .weightTraining).first { $0.id == exerciseId }
    }

    /// Recent sessions for a specific exercise (for L3 detail chart)
    func exerciseHistory(exerciseId: UUID) -> [ExerciseHistorySession] {
        let exerciseSets = sets.filter { $0.exercise_id == exerciseId && atlasWorkoutIds.contains($0.workout_id) }
        var byWorkout: [UUID: [ProgressSetRow]] = [:]
        for set in exerciseSets {
            byWorkout[set.workout_id, default: []].append(set)
        }
        return byWorkout.compactMap { workoutId, rows -> ExerciseHistorySession? in
            guard let date = workoutDate(forWorkoutId: workoutId) else { return nil }
            let weightedRows = rows.compactMap { row -> (weightLb: Double, reps: Int)? in
                guard let lb = weightLb(for: row), let reps = row.reps else { return nil }
                return (lb, reps)
            }
            guard !weightedRows.isEmpty else { return nil }
            let maxLb = weightedRows.map(\.weightLb).max() ?? 0
            let totalReps = weightedRows.reduce(0) { $0 + $1.reps }
            let totalVolume = weightedRows.map { $0.weightLb * Double($0.reps) }.reduce(0, +)
            return ExerciseHistorySession(
                date: date, maxWeightLb: maxLb, totalReps: totalReps,
                totalVolumeLb: totalVolume,
                sets: rows.sorted { $0.set_number < $1.set_number }.compactMap { row in
                    guard let weight = weightLb(for: row), let reps = row.reps else { return nil }
                    return (weight, reps)
                }
            )
        }
        .sorted { $0.date < $1.date }
        .suffix(12)
        .map { $0 }
    }

    /// Per-session sets for AI analysis (last 5 sessions, all sets with weight+reps)
    func exerciseSessionsForAI(exerciseId: UUID) -> (sessions: [(date: Date, sets: [(weightLb: Double, reps: Int)])], lastSetDate: Date?) {
        let exerciseSets = sets.filter { $0.exercise_id == exerciseId && atlasWorkoutIds.contains($0.workout_id) }
        var byWorkout: [UUID: [ProgressSetRow]] = [:]
        for set in exerciseSets {
            byWorkout[set.workout_id, default: []].append(set)
        }
        let sessions: [(date: Date, sets: [(weightLb: Double, reps: Int)])] = byWorkout.compactMap { workoutId, rows in
            guard let date = workoutDate(forWorkoutId: workoutId) else { return nil }
            let pairs = rows
                .sorted { $0.set_number < $1.set_number }
                .compactMap { row -> (weightLb: Double, reps: Int)? in
                    guard let lb = weightLb(for: row), let reps = row.reps else { return nil }
                    return (lb, reps)
                }
            guard !pairs.isEmpty else { return nil }
            return (date, pairs)
        }
        .sorted { $0.date < $1.date }
        .suffix(5)
        .map { $0 }

        let lastSetDate = sessions.last?.date
        return (sessions, lastSetDate)
    }

    // MARK: - Goal Management

    func setGoal(exerciseId: UUID, targetWeightLb: Double, userId: UUID) async -> Bool {
        let exerciseName = exercisesById[exerciseId]?.name ?? "unknown"
        AppLogger.data.debug("[PRGoal] Attempting to set goal for exercise: \(exerciseName, privacy: .private), id: \(exerciseId, privacy: .private(mask: .hash))")

        let weightedForExercise: [(set: ProgressSetRow, weightLb: Double)] = sets
            .filter { $0.exercise_id == exerciseId }
            .compactMap { set -> (set: ProgressSetRow, weightLb: Double)? in
                guard let weight = weightLb(for: set) else { return nil }
                return (set, weight)
            }
            .sorted {
                workoutDate(forWorkoutId: $0.set.workout_id) ?? .distantPast
                < workoutDate(forWorkoutId: $1.set.workout_id) ?? .distantPast
            }

        guard let firstWeighted = weightedForExercise.first else {
            AppLogger.data.error("[PRGoal] Save ERROR: no weighted sets found for exercise \(exerciseId)")
            return false
        }

        let best = weightedForExercise.map(\.weightLb).max() ?? firstWeighted.weightLb
        let inferredBaseline = min(firstWeighted.weightLb, best)
        let startingWeight = min(goalsByExerciseId[exerciseId]?.starting_weight_lb ?? inferredBaseline, inferredBaseline)
        let userIdString = userId.atlasId
        let exerciseIdString = exerciseId.uuidString.lowercased()
        SupabaseService.shared.logUserScopedQuery(table: "pr_goals", userId: userIdString)

        AppLogger.data.debug("[PRGoal] Saving goal: exercise_id=\(exerciseIdString, privacy: .private(mask: .hash)), target=\(targetWeightLb, privacy: .private), starting=\(startingWeight, privacy: .private), user_id=\(userIdString, privacy: .private(mask: .hash))")
        AppLogger.data.debug("[PRGoal] Target weight: \(targetWeightLb, privacy: .private), latest best: \(best, privacy: .private), baseline start: \(startingWeight, privacy: .private)")

        struct GoalUpsert: Encodable {
            let user_id: String
            let exercise_id: String
            let target_weight_lb: Double
            let target_reps: Int
            let starting_weight_lb: Double
            let started_at: String
        }
        struct GoalUpdate: Encodable {
            let target_weight_lb: Double
            let target_reps: Int
            let starting_weight_lb: Double
            let started_at: String
        }

        let row = GoalUpsert(
            user_id: userIdString,
            exercise_id: exerciseIdString,
            target_weight_lb: targetWeightLb,
            target_reps: 1,
            starting_weight_lb: startingWeight,
            started_at: Self.dateString(Date())
        )
        let update = GoalUpdate(
            target_weight_lb: targetWeightLb,
            target_reps: 1,
            starting_weight_lb: startingWeight,
            started_at: Self.dateString(Date())
        )

        do {
            // onConflict targets the unique constraint unique_user_exercise_goal (user_id, exercise_id)
            let response = try await supabase
                .from("pr_goals")
                .upsert(row, onConflict: "user_id,exercise_id")
                .execute()
            AppLogger.data.debug("[PRGoal] Supabase response: \(String(describing: response))")
            AppLogger.data.info("[PRGoal] Goal saved, refreshing view")

            await refreshGoal(exerciseId: exerciseId, userId: userId)
            NotificationCenter.default.post(name: .liftGoalsDidUpdate, object: userId)
            return true
        } catch {
            if let postgrestError = error as? PostgrestError, postgrestError.code == "42P10" {
                AppLogger.data.warning("[PRGoal] Upsert fallback: missing unique constraint for onConflict (42P10). Trying update-then-insert.")
                do {
                    let updateResponse = try await supabase
                        .from("pr_goals")
                        .update(update)
                        .eq("user_id", value: userIdString)
                        .eq("exercise_id", value: exerciseIdString)
                        .execute()
                    AppLogger.data.debug("[PRGoal] Fallback update response: \(String(describing: updateResponse))")

                    let existing: [Goals.Lift] = try await supabase
                        .from("pr_goals")
                        .select("id, exercise_id, target_weight_lb, target_reps, starting_weight_lb, started_at, achieved_at")
                        .eq("user_id", value: userIdString)
                        .eq("exercise_id", value: exerciseIdString)
                        .order("started_at", ascending: false)
                        .limit(1)
                        .execute()
                        .value

                    if existing.isEmpty {
                        let insertResponse = try await supabase
                            .from("pr_goals")
                            .insert(row)
                            .execute()
                        AppLogger.data.debug("[PRGoal] Fallback insert response: \(String(describing: insertResponse))")
                    }

                    await refreshGoal(exerciseId: exerciseId, userId: userId)
                    NotificationCenter.default.post(name: .liftGoalsDidUpdate, object: userId)
                    return true
                } catch {
                    AppLogger.data.error("[PRGoal] ERROR: \(error)")
                    return false
                }
            }
            AppLogger.data.error("[PRGoal] Save ERROR: \(error)")
            return false
        }
    }

    func refreshGoal(exerciseId: UUID, userId: UUID) async {
        let userIdString = userId.atlasId
        let exerciseIdString = exerciseId.uuidString.lowercased()
        SupabaseService.shared.logUserScopedQuery(table: "pr_goals", userId: userIdString)

        do {
            let goalRows: [Goals.Lift] = try await supabase
                .from("pr_goals")
                .select("id, exercise_id, target_weight_lb, target_reps, starting_weight_lb, started_at, achieved_at")
                .eq("user_id", value: userIdString)
                .eq("exercise_id", value: exerciseIdString)
                .order("started_at", ascending: false)
                .limit(1)
                .execute()
                .value

            if let latest = goalRows.first {
                goalsByExerciseId[exerciseId] = latest
                AppLogger.data.debug("[PRGoal] Refreshed goal: exercise_id=\(exerciseIdString, privacy: .private(mask: .hash)), target=\(latest.target_weight_lb, privacy: .private), starting=\(latest.starting_weight_lb, privacy: .private)")
            } else {
                goalsByExerciseId.removeValue(forKey: exerciseId)
                AppLogger.data.warning("[PRGoal] Refreshed goal: no goal found for exercise_id=\(exerciseIdString)")
            }
        } catch {
            AppLogger.data.error("[PRGoal] ERROR: \(error)")
        }
    }
}
