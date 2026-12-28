import Foundation
import HealthKit
import OSLog
import Supabase

/// The calendar, weeks, streaks and the small charts.
extension ProgressViewModel {
    // MARK: - Quick flags

    var hasRunWorkouts: Bool {
        workouts.contains { $0.workoutType == "run" }
    }

    // MARK: - Calendar + Summary

    func workouts(inMonth month: Date) -> [ProgressWorkout] {
        workouts.filter { calendar.isDate($0.startedAt, equalTo: month, toGranularity: .month) }
    }

    func monthSummary(for month: Date) -> MonthSummary {
        let rows = workouts(inMonth: month)
        let lifts = rows.filter { $0.workoutType == "lift" }.count
        let runs = rows.filter { $0.workoutType == "run" }.count
        let other = max(0, rows.count - lifts - runs)
        return MonthSummary(total: rows.count, lifts: lifts, runs: runs, other: other)
    }

    func workoutsByDay(inMonth month: Date) -> [Date: [ProgressWorkout]] {
        var map: [Date: [ProgressWorkout]] = [:]
        for workout in workouts(inMonth: month) {
            let day = calendar.startOfDay(for: workout.startedAt)
            map[day, default: []].append(workout)
        }
        return map
    }

    func workouts(onDay day: Date) -> [ProgressWorkout] {
        workouts
            .filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func sourceForWorkout(_ workoutId: UUID) -> WorkoutFeedItem.Source {
        atlasWorkoutDates[workoutId] == nil ? .healthKit : .atlas
    }

    func runStats(for workoutId: UUID) -> RunStats? {
        if let hk = hkRunStats[workoutId] {
            return RunStats(
                distanceKm: hk.distanceKm,
                avgPaceSecPerKm: hk.avgPaceSecPerKm,
                avgHeartRate: nil,
                elevationGainM: nil
            )
        }
        return savedRuns[workoutId]
    }

    func liftStats(for workoutId: UUID) -> LiftStats? {
        let rows = (sets + openedMonths.values.flatMap(\.atlas.sets)).filter { $0.workout_id == workoutId }
        guard !rows.isEmpty else { return nil }
        return LiftStats(
            exerciseCount: Set(rows.map(\.exercise_id)).count,
            totalSets: rows.count
        )
    }

    /// Richer lift data for the day-activity narrative card.
    func liftNarrativeStats(for workoutId: UUID) -> LiftNarrativeStats {
        let rows = sets.filter { $0.workout_id == workoutId }
        guard !rows.isEmpty else {
            return LiftNarrativeStats(exerciseCount: 0, totalSets: 0,
                                      totalVolumeLb: 0, heaviestLiftLb: 0, prExercises: [])
        }
        let exIds = Set(rows.map(\.exercise_id))

        // Total volume: weight × reps (each-hand doubles the effective load)
        let totalVolumeLb = rows.compactMap { row -> Double? in
            guard let base = volumeWeightLb(for: row), let reps = row.reps, base > 0 else { return nil }
            return base * Double(reps)
        }.reduce(0, +)

        // Heaviest single set (raw weight, not doubled for each-hand)
        let heaviestLb = rows.compactMap { weightLb(for: $0) }.filter { $0 > 0 }.max() ?? 0

        // PR detection: today's max for an exercise must beat every PREVIOUS day's max
        let todayStart = calendar.startOfDay(for: Date())
        var prs: [String] = []
        for exId in exIds {
            let todayMax = rows
                .filter { $0.exercise_id == exId }
                .compactMap { weightLb(for: $0) }
                .filter { $0 > 0 }
                .max() ?? 0
            guard todayMax > 0 else { continue }

            let prevBest = sets
                .filter { $0.exercise_id == exId && $0.workout_id != workoutId }
                .compactMap { row -> Double? in
                    guard let d = workoutDate(forWorkoutId: row.workout_id),
                          calendar.startOfDay(for: d) < todayStart else { return nil }
                    return weightLb(for: row)
                }
                .filter { $0 > 0 }
                .max() ?? 0

            if todayMax > prevBest, let name = exercisesById[exId]?.name {
                prs.append(name)
            }
        }

        return LiftNarrativeStats(
            exerciseCount: exIds.count,
            totalSets: rows.count,
            totalVolumeLb: totalVolumeLb,
            heaviestLiftLb: heaviestLb,
            prExercises: prs
        )
    }

    func weeklyCompletion(for month: Date) -> [WeeklyCompletion] {
        let monthStart = month.startOfMonth(using: calendar)
        let monthEnd = month.endOfMonth(using: calendar)
        var cursor = startOfWeek(for: monthStart)
        var out: [WeeklyCompletion] = []

        while cursor <= monthEnd {
            let weekEnd = calendar.date(byAdding: .day, value: 7, to: cursor) ?? cursor
            let hasWorkout = workouts.contains { workout in
                workout.startedAt >= cursor && workout.startedAt < weekEnd
            }
            out.append(WeeklyCompletion(id: cursor, weekStart: cursor, hasWorkout: hasWorkout))
            cursor = weekEnd
        }

        return out
    }

    func consecutiveWorkoutWeekStreak() -> Int {
        Self.consecutiveWorkoutWeekStreak(
            workouts: workouts,
            referenceDate: Date(),
            calendar: calendar
        )
    }

    /// Pure streak calculation used by the dashboard and deterministic tests.
    /// A week runs Monday through Sunday, matching the Progress calendar.
    nonisolated static func consecutiveWorkoutWeekStreak(
        workouts: [ProgressWorkout],
        referenceDate: Date,
        calendar: Calendar
    ) -> Int {
        var mondayCalendar = calendar
        mondayCalendar.firstWeekday = 2
        let components = mondayCalendar.dateComponents(
            [.yearForWeekOfYear, .weekOfYear],
            from: referenceDate
        )
        var cursor = mondayCalendar.date(from: components)
            ?? mondayCalendar.startOfDay(for: referenceDate)
        var streak = 0

        while true {
            guard let next = mondayCalendar.date(byAdding: .day, value: 7, to: cursor),
                  next > cursor else { break }
            let hasWorkout = workouts.contains { $0.startedAt >= cursor && $0.startedAt < next }
            if hasWorkout {
                streak += 1
                guard let previous = mondayCalendar.date(byAdding: .day, value: -7, to: cursor),
                      previous < cursor else { break }
                cursor = previous
            } else {
                break
            }
        }

        return streak
    }

    // MARK: - Category Cards

    func sessionsThisWeek(for category: ProgressCategory) -> Int {
        workoutsForCategory(category, weekOffset: 0).count
    }

    func trend(for category: ProgressCategory) -> ProgressTrend {
        let thisWeek = weekVolume(for: category, weekOffset: 0)
        let lastWeek = weekVolume(for: category, weekOffset: -1)

        guard lastWeek > 0 else {
            return thisWeek > 0 ? .improving : .maintaining
        }

        let ratio = (thisWeek - lastWeek) / lastWeek
        if ratio > 0.05 { return .improving }
        if ratio < -0.05 { return .declining }
        return .maintaining
    }

    // MARK: - Public Sparkline Data (last weeks, oldest first)

    /// Total lifting volume (lb × reps) per week for the last `weeks` weeks.
    func weeklyLiftVolume(weeks: Int = 8) -> [Double] {
        let base = startOfWeek(for: Date())
        return (0..<weeks).reversed().map { offset in
            guard let weekStart = calendar.date(byAdding: .day, value: -(offset * 7), to: base),
                  let weekEnd   = calendar.date(byAdding: .day, value: 7, to: weekStart) else { return 0 }
            let ids = Set(workouts
                .filter { $0.workoutType == "lift" && $0.startedAt >= weekStart && $0.startedAt < weekEnd }
                .map(\.id))
            return sets
                .filter { ids.contains($0.workout_id) }
                .reduce(0.0) { total, s in
                    guard let w = volumeWeightLb(for: s), let r = s.reps else { return total }
                    return total + w * Double(r)
                }
        }
    }

    /// Total workout count per week for the last `weeks` weeks (all types).
    func weeklySessionCount(weeks: Int = 8) -> [Int] {
        let base = startOfWeek(for: Date())
        return (0..<weeks).reversed().map { offset in
            guard let weekStart = calendar.date(byAdding: .day, value: -(offset * 7), to: base),
                  let weekEnd   = calendar.date(byAdding: .day, value: 7, to: weekStart) else { return 0 }
            return workouts.filter { $0.startedAt >= weekStart && $0.startedAt < weekEnd }.count
        }
    }

    /// Weekly running mileage (km) for the last `weeks` weeks.
    func weeklyRunMileage(weeks: Int = 8) -> [Double] {
        let base = startOfWeek(for: Date())
        return (0..<weeks).reversed().map { offset in
            guard let weekStart = calendar.date(byAdding: .day, value: -(offset * 7), to: base),
                  let weekEnd   = calendar.date(byAdding: .day, value: 7, to: weekStart) else { return 0 }
            return workouts
                .filter { $0.workoutType == "run" && $0.startedAt >= weekStart && $0.startedAt < weekEnd }
                .reduce(0.0) { $0 + (runStats(for: $1.id)?.distanceKm ?? 0) }
        }
    }

    /// Lifting sessions this month.
    var liftSessionsThisMonth: Int {
        workouts(inMonth: Date()).filter { $0.workoutType == "lift" }.count
    }

    /// Running sessions this month.
    var runSessionsThisMonth: Int {
        workouts(inMonth: Date()).filter { $0.workoutType == "run" }.count
    }

    /// Average pace string across all runs (e.g. "9:42 /mi").
    var avgRunPaceDisplay: String? {
        let paces = workouts.filter { $0.workoutType == "run" }
            .compactMap { runStats(for: $0.id)?.avgPaceSecPerKm }
        guard !paces.isEmpty else { return nil }
        let avg = paces.reduce(0, +) / paces.count
        // Convert sec/km to min:sec/mi
        let secPerMile = Int(Double(avg) * 1.60934)
        let m = secPerMile / 60; let s = secPerMile % 60
        return String(format: "%d:%02d /mi", m, s)
    }

    /// Weekly streak data: last N weeks, true = had a workout.
    func weeklyStreakData(weeks: Int = 10) -> [Bool] {
        let base = startOfWeek(for: Date())
        return (0..<weeks).reversed().map { offset in
            guard let weekStart = calendar.date(byAdding: .day, value: -(offset * 7), to: base),
                  let weekEnd   = calendar.date(byAdding: .day, value: 7, to: weekStart) else { return false }
            return workouts.contains { $0.startedAt >= weekStart && $0.startedAt < weekEnd }
        }
    }
}
