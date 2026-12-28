import Foundation
import HealthKit
import OSLog
import Supabase

/// Runs, best efforts and running goals.
extension ProgressViewModel {
    // MARK: - Running Detail
    func loadHKRunStats() async {
        guard !isLoadingRunStats else { return }
        let runs = workouts.filter { $0.workoutType == "run" }
        guard !runs.isEmpty, hk.isAvailable else { return }

        isLoadingRunStats = true
        defer { isLoadingRunStats = false }

        let rawWorkouts = await hk.fetchRawWorkouts(from: Self.loadedFrom(calendar: calendar))
        let runWorkouts = rawWorkouts.filter { $0.workoutActivityType == .running }

        var stats: [UUID: (distanceKm: Double, avgPaceSecPerKm: Int?)] = [:]
        for workout in runWorkouts {
            if let details = await hk.buildFeedItem(from: workout).runStats {
                let pace: Int? = details.distanceKm > 0
                    ? Int(workout.duration / details.distanceKm)
                    : nil
                stats[workout.uuid] = (details.distanceKm, pace)
            }
        }

        // Atlas runs that absorbed an HK run have an Atlas UUID (different from HK UUID).
        // Alias those Atlas UUIDs so runStats(for: atlasUUID) finds the correct HK stats.
        let atlasRuns = workouts.filter { $0.workoutType == "run" }
        for atlasRun in atlasRuns {
            guard stats[atlasRun.id] == nil,
                  let rawHealthId = atlasRun.appleHealthId,
                  let healthId = UUID(uuidString: rawHealthId),
                  let entry = stats[healthId] else { continue }
            stats[atlasRun.id] = entry
        }
        for hkWorkout in runWorkouts {
            guard let entry = stats[hkWorkout.uuid] else { continue }
            let hkTime = hkWorkout.startDate.timeIntervalSince1970
            if let atlasRun = atlasRuns.first(where: {
                abs($0.startedAt.timeIntervalSince1970 - hkTime) <= 90
                && stats[$0.id] == nil               // don't overwrite a direct HK match
            }) {
                stats[atlasRun.id] = entry
            }
        }

        hkRunStats = stats
    }

    func runningSummary() -> RunningProgressSummary {
        let runs = workouts.filter { $0.workoutType == "run" }

        let paceValues = runs.compactMap { runStats(for: $0.id)?.avgPaceSecPerKm }
        let currentPace: Int? = paceValues.isEmpty ? nil : Int((Double(paceValues.reduce(0, +)) / Double(paceValues.count)).rounded())
        let explicitPaceGoal = runningGoals[.pace]?.targetPaceSecPerKm
        let targetPace: Int? = explicitPaceGoal ?? currentPace.map { max(120, Int(Double($0) * 0.9)) }

        let progressFraction: Double? = {
            guard let currentPace, let targetPace, currentPace > 0 else { return nil }
            return min(max(Double(targetPace) / Double(currentPace), 0), 1)
        }()

        let currentWeekStart = startOfWeek(for: Date())
        var mileage: [Double] = []
        for index in stride(from: 7, through: 0, by: -1) {
            guard let weekStart = calendar.date(byAdding: .day, value: -(index * 7), to: currentWeekStart),
                  let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) else {
                mileage.append(0)
                continue
            }

            let total = runs.reduce(0.0) { partial, workout in
                guard workout.startedAt >= weekStart,
                      workout.startedAt < weekEnd,
                      let distance = runStats(for: workout.id)?.distanceKm else {
                    return partial
                }
                return partial + distance
            }
            mileage.append(total)
        }

        return RunningProgressSummary(
            currentEasyPaceSecPerKm: currentPace,
            targetEasyPaceSecPerKm: targetPace,
            progressFraction: progressFraction,
            weeklyMileageKm: mileage,
            vo2MaxTrend: nil
        )
    }

    func runningBestEfforts() -> RunBestEffort {
        let runs = workouts.filter { $0.workoutType == "run" }

        // Longest distance
        let distanceRuns = runs.compactMap { run -> (run: ProgressWorkout, km: Double)? in
            guard let km = runStats(for: run.id)?.distanceKm else { return nil }
            return (run, km)
        }
        let longestDistRun = distanceRuns.max { $0.km < $1.km }

        // Fastest avg pace (only for runs with meaningful distance ≥ 1 km)
        let paceRuns = distanceRuns.filter { $0.km >= 1 }.compactMap { entry -> (run: ProgressWorkout, pace: Int, km: Double)? in
            guard let pace = runStats(for: entry.run.id)?.avgPaceSecPerKm else { return nil }
            return (entry.run, pace, entry.km)
        }
        let fastestPaceEntry = paceRuns.min { $0.pace < $1.pace }

        // Longest duration
        let durationRuns = runs.compactMap { run -> (run: ProgressWorkout, seconds: Int)? in
            guard let s = run.durationSeconds, s > 0 else { return nil }
            return (run, s)
        }
        let longestDurRun = durationRuns.max { $0.seconds < $1.seconds }

        return RunBestEffort(
            longestDistanceKm: longestDistRun?.km,
            longestDistanceDate: longestDistRun?.run.startedAt,
            fastestPaceSecPerKm: fastestPaceEntry?.pace,
            fastestPaceDate: fastestPaceEntry?.run.startedAt,
            fastestPaceDistanceKm: fastestPaceEntry?.km,
            longestDurationSeconds: longestDurRun?.seconds,
            longestDurationDate: longestDurRun?.run.startedAt
        )
    }

    func lifetimeSnapshot() -> FitnessLifetimeSnapshot {
        let lifts  = workouts.filter { $0.workoutType == "lift" }
        let runs   = workouts.filter { $0.workoutType == "run" }
        let swims  = workouts.filter { $0.workoutType == "swim" }
        let cycles = workouts.filter { $0.workoutType == "cycle" }
        let walks  = workouts.filter { $0.workoutType == "walk" }

        let firstDate = workouts.map(\.startedAt).min()
        let totalDistKm = runs.compactMap { runStats(for: $0.id)?.distanceKm }.reduce(0, +)
        let totalSec = workouts.compactMap(\.durationSeconds).reduce(0, +)
        let totalMinutes = totalSec / 60
        let exerciseCount = exercisesById.count

        return FitnessLifetimeSnapshot(
            totalWorkouts: workouts.count,
            totalLifts: lifts.count,
            totalRuns: runs.count,
            totalSwims: swims.count,
            totalCycles: cycles.count,
            totalWalks: walks.count,
            firstWorkoutDate: firstDate,
            totalDistanceKm: totalDistKm,
            totalActiveMinutes: totalMinutes,
            exercisesTracked: exerciseCount
        )
    }

    func runningGoal(for type: RunGoalType) -> RunGoal? {
        runningGoals[type]
    }

    /// From 0 to 1. The dashboard and the goal list use the same answer.
    func runGoalProgress(for type: RunGoalType, summary: RunningProgressSummary) -> Double? {
        runningGoals[type].flatMap { runLog.progress(toward: $0) }?.fraction
    }

    func saveRunGoal(
        type: RunGoalType,
        userId: UUID,
        targetDistanceKm: Double?,
        targetDurationSeconds: Int?,
        targetPaceSecPerKm: Int?,
        paceBasis: RunPaceBasis?,
        paceBasisValue: Double?
    ) async -> Bool {
        struct RunGoalUpsert: Encodable {
            let user_id: String
            let goal_type: String
            let target_distance_km: OrNull<Double>
            let target_duration_seconds: OrNull<Int>
            let target_pace_sec_per_km: OrNull<Int>
            let pace_basis: OrNull<String>
            let pace_basis_value: OrNull<Double>
        }
        struct RunGoalPatch: Encodable {
            let target_distance_km: OrNull<Double>
            let target_duration_seconds: OrNull<Int>
            let target_pace_sec_per_km: OrNull<Int>
            let pace_basis: OrNull<String>
            let pace_basis_value: OrNull<Double>
        }
        struct RunGoalLegacyUpsert: Encodable {
            let user_id: String
            let goal_type: String
            let target_distance_km: Double?
            let target_duration_seconds: Int?
            let target_pace_sec_per_km: Int?
        }
        struct RunGoalLegacyPatch: Encodable {
            let target_distance_km: Double?
            let target_duration_seconds: Int?
            let target_pace_sec_per_km: Int?
        }

        let userIdValue = userId.atlasId
        let row = RunGoalUpsert(
            user_id: userIdValue,
            goal_type: type.dbValue,
            target_distance_km: OrNull(targetDistanceKm),
            target_duration_seconds: OrNull(targetDurationSeconds),
            target_pace_sec_per_km: OrNull(targetPaceSecPerKm),
            pace_basis: OrNull(paceBasis?.dbValue),
            pace_basis_value: OrNull(paceBasisValue)
        )
        let patch = RunGoalPatch(
            target_distance_km: OrNull(targetDistanceKm),
            target_duration_seconds: OrNull(targetDurationSeconds),
            target_pace_sec_per_km: OrNull(targetPaceSecPerKm),
            pace_basis: OrNull(paceBasis?.dbValue),
            pace_basis_value: OrNull(paceBasisValue)
        )
        let legacyGoalType = type.legacyDbValue
        let legacyRow = RunGoalLegacyUpsert(
            user_id: userIdValue,
            goal_type: legacyGoalType,
            target_distance_km: targetDistanceKm,
            target_duration_seconds: targetDurationSeconds,
            target_pace_sec_per_km: targetPaceSecPerKm
        )
        let legacyPatch = RunGoalLegacyPatch(
            target_distance_km: targetDistanceKm,
            target_duration_seconds: targetDurationSeconds,
            target_pace_sec_per_km: targetPaceSecPerKm
        )

        SupabaseService.shared.logUserScopedQuery(table: "run_goals", userId: userIdValue)
        AppLogger.data.debug("[RunGoal] Attempting save: user_id=\(userIdValue, privacy: .private(mask: .hash)), type=\(type.rawValue, privacy: .private), distanceKm=\(String(describing: targetDistanceKm), privacy: .private), durationSec=\(String(describing: targetDurationSeconds), privacy: .private), paceSecPerKm=\(String(describing: targetPaceSecPerKm), privacy: .private), basis=\(String(describing: paceBasis?.dbValue), privacy: .private), basisValue=\(String(describing: paceBasisValue), privacy: .private)")

        // Preferred path: modern upsert using the latest schema.
        do {
            _ = try await supabase
                .from("run_goals")
                .upsert(row, onConflict: "user_id,goal_type")
                .execute()
            await refreshRunGoals(userId: userId)
            NotificationCenter.default.post(name: .runGoalsDidUpdate, object: userId)
            AppLogger.data.info("[RunGoal] Saved on Supabase (modern upsert): user_id=\(userIdValue, privacy: .private(mask: .hash)), type=\(type.rawValue, privacy: .private)")
            return true
        } catch {
            AppLogger.data.error("[RunGoal] modern upsert FAILED. FULL ERROR: \(error)")
        }

        // Fallback path 1: update-then-insert for modern schemas where onConflict isn't usable.
        do {
            _ = try await supabase
                .from("run_goals")
                .update(patch)
                .eq("user_id", value: userIdValue)
                .eq("goal_type", value: type.dbValue)
                .execute()

            do {
                _ = try await supabase
                    .from("run_goals")
                    .insert(row)
                    .execute()
            } catch let insertError as PostgrestError where insertError.code == "23505" {
                // Row already existed and was updated above.
            }

            await refreshRunGoals(userId: userId)
            NotificationCenter.default.post(name: .runGoalsDidUpdate, object: userId)
            AppLogger.data.info("[RunGoal] Saved on Supabase (modern update/insert): user_id=\(userIdValue, privacy: .private(mask: .hash)), type=\(type.rawValue, privacy: .private)")
            return true
        } catch {
            AppLogger.data.error("[RunGoal] modern update/insert failed: \(error)")
        }

        // Fallback path 2: legacy schema compatibility (goal_type: time/speed, no pace basis columns).
        do {
            _ = try await supabase
                .from("run_goals")
                .upsert(legacyRow, onConflict: "user_id,goal_type")
                .execute()
            await refreshRunGoals(userId: userId)
            NotificationCenter.default.post(name: .runGoalsDidUpdate, object: userId)
            AppLogger.data.info("[RunGoal] Saved on Supabase (legacy upsert): user_id=\(userIdValue, privacy: .private(mask: .hash)), type=\(legacyGoalType, privacy: .private)")
            return true
        } catch {
            AppLogger.data.error("[RunGoal] legacy upsert failed: \(error)")
        }

        do {
            _ = try await supabase
                .from("run_goals")
                .update(legacyPatch)
                .eq("user_id", value: userIdValue)
                .eq("goal_type", value: legacyGoalType)
                .execute()

            do {
                _ = try await supabase
                    .from("run_goals")
                    .insert(legacyRow)
                    .execute()
            } catch let insertError as PostgrestError where insertError.code == "23505" {
                // Row already existed and was updated above.
            }

            await refreshRunGoals(userId: userId)
            NotificationCenter.default.post(name: .runGoalsDidUpdate, object: userId)
            AppLogger.data.info("[RunGoal] Saved on Supabase (legacy update/insert): user_id=\(userIdValue, privacy: .private(mask: .hash)), type=\(legacyGoalType, privacy: .private)")
            return true
        } catch {
            AppLogger.data.error("[RunGoal] save FAILED all paths. FULL ERROR: \(error)")
            return false
        }
    }

    func refreshRunGoals(userId: UUID) async {
        runningGoals = await fetchRunGoals(userId: userId)
    }

    func fetchRunGoals(userId: UUID) async -> [RunGoalType: RunGoal] {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "run_goals", userId: userIdValue)
        do {
            return try await Goals(account: userId, client: supabase).running()
        } catch {
            AppLogger.data.error("[RunGoal] modern fetch failed, trying legacy fallback: \(error)")
            do {
                let rows: [ProgressRunGoalLegacyRow] = try await supabase
                    .from("run_goals")
                    .select("id, goal_type, target_distance_km, target_duration_seconds, target_pace_sec_per_km")
                    .eq("user_id", value: userIdValue)
                    .execute()
                    .value

                var out: [RunGoalType: RunGoal] = [:]
                for row in rows {
                    guard let type = RunGoalType(dbValue: row.goal_type) else { continue }
                    if out[type] != nil { continue }
                    out[type] = RunGoal(
                        id: row.id,
                        type: type,
                        targetDistanceKm: row.target_distance_km,
                        targetDurationSeconds: row.target_duration_seconds,
                        targetPaceSecPerKm: row.target_pace_sec_per_km,
                        paceBasis: nil,
                        paceBasisValue: nil
                    )
                }
                return out
            } catch {
                AppLogger.data.error("[RunGoal] fetch failed (legacy fallback): \(error)")
                return [:]
            }
        }
    }
}
