import OSLog
import Foundation
import HealthKit
import Supabase

// MARK: - Progress Models

enum ProgressCategory: String, CaseIterable, Identifiable {
    case weightTraining
    case running

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weightTraining: return "Weight Training"
        case .running: return "Running"
        }
    }

    var subtitle: String {
        switch self {
        case .weightTraining: return "all lifting sessions"
        case .running: return "speed, long, easy"
        }
    }

    var symbol: String {
        switch self {
        case .weightTraining: return "dumbbell.fill"
        case .running: return "figure.run"
        }
    }

    var accent: String {
        switch self {
        case .running: return "#0A84FF"
        case .weightTraining: return "#30D158"
        }
    }
}

enum ProgressTrend {
    case improving
    case maintaining
    case declining

    var symbol: String {
        switch self {
        case .improving: return "arrow.up"
        case .maintaining: return "arrow.right"
        case .declining: return "arrow.down"
        }
    }

    var shortLabel: String {
        switch self {
        case .improving: return "improving"
        case .maintaining: return "maintaining"
        case .declining: return "declining"
        }
    }

    var longLabel: String {
        switch self {
        case .improving: return "Improving"
        case .maintaining: return "Stalling"
        case .declining: return "Declining"
        }
    }
}

struct ProgressWorkout: Identifiable, Hashable {
    let id: UUID
    let workoutType: String
    let workoutSubtype: String?
    let title: String?
    let startedAt: Date
    let endedAt: Date?
    let durationSeconds: Int?
    let appleHealthId: String?

    var iconSymbol: String {
        switch workoutType {
        case "lift": return "dumbbell"
        case "run": return "figure.run"
        case "swim": return "figure.pool.swim"
        case "cycle": return "figure.outdoor.cycle"
        default: return "bolt.heart"
        }
    }

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        switch workoutType {
        case "lift": return "Weight Training"
        case "run": return "Running"
        case "swim": return "Swimming"
        case "cycle": return "Cycling"
        default: return "Workout"
        }
    }

    /// The subtype formatted as a secondary label (e.g. "Long Run", "Push")
    var subtypeLabel: String? {
        guard let subtype = workoutSubtype, !subtype.isEmpty else { return nil }
        let hiddenSubtypes: Set<String> = ["none", "no_tag", "untagged"]
        if hiddenSubtypes.contains(subtype.lowercased()) { return nil }
        return subtype
            .split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

struct MonthSummary {
    let total: Int
    let lifts: Int
    let runs: Int
    let other: Int
}

struct WeeklyCompletion: Identifiable {
    let id: Date
    let weekStart: Date
    let hasWorkout: Bool
}

struct ExerciseProgressItem: Identifiable {
    let id: UUID
    let name: String
    let currentWeightLb: Double
    let startWeightLb: Double
    let targetWeightLb: Double
    let progressFraction: Double
    let lastHitDate: Date?
    let trend: ProgressTrend
}

struct ExerciseHistorySession {
    let date: Date
    let maxWeightLb: Double
    let totalReps: Int
    let totalVolumeLb: Double
    let sets: [(weightLb: Double, reps: Int)]
}

struct RunningProgressSummary {
    let currentEasyPaceSecPerKm: Int?
    let targetEasyPaceSecPerKm: Int?
    let progressFraction: Double?
    let weeklyMileageKm: [Double] // oldest -> newest (8 weeks)
    let vo2MaxTrend: [Double]? // optional if available
}

struct RunBestEffort {
    let longestDistanceKm: Double?
    let longestDistanceDate: Date?
    let fastestPaceSecPerKm: Int?
    let fastestPaceDate: Date?
    let fastestPaceDistanceKm: Double?
    let longestDurationSeconds: Int?
    let longestDurationDate: Date?
}

struct LiftNarrativeStats {
    let exerciseCount: Int
    let totalSets: Int
    let totalVolumeLb: Double       // 0 when no weight data available
    let heaviestLiftLb: Double      // max weight on any single set
    let prExercises: [String]       // exercise names where today set a new all-time max
}

struct FitnessLifetimeSnapshot {
    let totalWorkouts: Int
    let totalLifts: Int
    let totalRuns: Int
    let totalSwims: Int
    let totalCycles: Int
    let totalWalks: Int
    let firstWorkoutDate: Date?
    let totalDistanceKm: Double
    let totalActiveMinutes: Int
    let exercisesTracked: Int
}

// MARK: - Supabase Rows

private struct ProgressWorkoutRow: Decodable, Identifiable {
    let id: UUID
    let user_id: UUID
    let workout_type: String
    let workout_subtype: String?
    let title: String?
    let started_at: String
    let ended_at: String?
    let duration_seconds: Int?
    let apple_health_id: String?
    let run_details: RunDetailsRow?
    let workout_sets: [ProgressSetRow]
}

private struct ProgressSetRow: Decodable {
    let id: UUID
    let workout_id: UUID
    let exercise_id: UUID
    let set_number: Int
    let weight_kg: Double?
    let weight_lb: Double?
    let reps: Int?
    let is_each_hand: Bool?
    let created_at: String
    let exercises: ProgressExerciseRow?
}

private struct ProgressExerciseRow: Decodable {
    let id: UUID
    let name: String
    let muscle_group: String
}

private struct ProgressRunGoalLegacyRow: Decodable {
    let id: UUID
    let goal_type: String
    let target_distance_km: Double?
    let target_duration_seconds: Int?
    let target_pace_sec_per_km: Int?
}

// MARK: - ProgressViewModel

@MainActor
@Observable
final class ProgressViewModel {

    var isLoading: Bool = false
    /// The last load couldn't read the saved workouts, so the numbers here can be old or only from Health.
    private(set) var loadFailed = false
    private var hasLoaded = false
    private var lastAtlas: AtlasData?
    var savedSetCount: Int { sets.count }

    private struct AtlasData {
        var workouts: [ProgressWorkout] = []
        var runs: [UUID: RunStats] = [:]
        var sets: [ProgressSetRow] = []
        var exercises: [UUID: ProgressExerciseRow] = [:]
        var goals: [UUID: Goals.Lift] = [:]
    }

    // workouts = HK workouts (calendar + run summary) + Atlas lifts (strength progress)
    private(set) var workouts: [ProgressWorkout] = []
    // HK workouts cached per month for the calendar (month start → items)
    private var openedMonths: [Date: (health: [ProgressWorkout], atlas: AtlasData)] = [:]
    /// Older months whose saved workouts didn't load. Opening the month again tries once more.
    private(set) var failedMonths: Set<Date> = []
    private var lastHealth: [ProgressWorkout] = []

    private var savedRuns: [UUID: RunStats] = [:]
    private var sets: [ProgressSetRow] = []
    private var exercisesById: [UUID: ProgressExerciseRow] = [:]
    private var goalsByExerciseId: [UUID: Goals.Lift] = [:]
    private(set) var runningGoals: [RunGoalType: RunGoal] = [:]
    // Supabase workout IDs that have sets (atlas-only + hk-linked with context)
    private var atlasWorkoutIds: Set<UUID> = []
    // Date lookup by Supabase workout ID (needed for HK-linked context workouts)
    private var atlasWorkoutDates: [UUID: Date] = [:]

    private let supabase: SupabaseClient
    private let hk = HealthKitService.shared
    private let calendar = Calendar.current

    init(supabase: SupabaseClient = SupabaseService.shared.client) { self.supabase = supabase }

    private static let isoFull: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoBasic: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    // MARK: - Load (called on appear and after sync)

    func loadIfNeeded(userId: UUID) async {
        guard !hasLoaded else { return }
        await load(userId: userId)
    }

    func load(userId: UUID) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        // Load in parallel: HK workouts (last 13 months) + Atlas-only Supabase workouts
        async let hkTask: [ProgressWorkout] = fetchHKWorkouts()
        async let atlasTask = fetchAtlasData(userId: userId)
        async let runGoalsTask: [RunGoalType: RunGoal] = fetchRunGoals(userId: userId)

        let (hkWorkouts, fetched, loadedRunGoals) = await (hkTask, atlasTask, runGoalsTask)
        loadFailed = fetched == nil
        lastAtlas = fetched ?? lastAtlas
        lastHealth = hkWorkouts
        combine()
        runningGoals = loadedRunGoals

        AppLogger.data.info("[Progress] Loaded \(hkWorkouts.count) HK workouts + \(self.lastAtlas?.workouts.count ?? 0) Atlas workouts")
        hasLoaded = !loadFailed
    }

    /// Shows each workout once. The Atlas version of a workout that is also in Apple Health stays, because it has the details.
    private func combine() {
        let atlas = lastAtlas ?? AtlasData()
        let saved = atlas.workouts + openedMonths.values.flatMap(\.atlas.workouts)
        let starts = saved.map { $0.startedAt.timeIntervalSince1970 }
        let absorbed = Set(saved.compactMap { $0.appleHealthId?.lowercased() })
        let health = (lastHealth + openedMonths.values.flatMap(\.health)).filter { workout in
            // Clocks differ by up to 90 seconds.
            !absorbed.contains(workout.id.atlasId)
                && !starts.contains { abs($0 - workout.startedAt.timeIntervalSince1970) <= 90 }
        }
        var seen = Set<UUID>()
        workouts = (saved + health).filter { seen.insert($0.id).inserted }.sorted { $0.startedAt > $1.startedAt }
        savedRuns = openedMonths.values.reduce(atlas.runs) { $0.merging($1.atlas.runs) { first, _ in first } }
        sets = atlas.sets
        exercisesById = atlas.exercises
        goalsByExerciseId = atlas.goals
        atlasWorkoutIds = Set(atlas.sets.map(\.workout_id))
        atlasWorkoutDates = Dictionary(saved.map { ($0.id, $0.startedAt) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - An older month in the calendar

    /// Records and trends keep to the loaded year. This only fills the calendar.
    func loadMonthIfNeeded(_ month: Date, userId: UUID) async {
        guard let month = calendar.dateInterval(of: .month, for: month),
              month.start < Self.loadedFrom(calendar: calendar), openedMonths[month.start] == nil else { return }
        async let health = hk.fetchWorkouts(inMonth: month.start)
        do {
            let atlas = try await savedWorkouts(of: userId, from: month.start, to: month.end)
            openedMonths[month.start] = (await health.map { item in
                ProgressWorkout(id: item.id, workoutType: item.workoutType, workoutSubtype: item.workoutSubtype, title: item.title,
                                startedAt: item.startedAt, endedAt: item.endedAt, durationSeconds: item.durationSeconds,
                                appleHealthId: item.appleHealthId)
            }, atlas)
            failedMonths.remove(month.start)
            combine()
        } catch {
            AppLogger.data.error("[Progress] An older month failed to load: \(error)")
            failedMonths.insert(month.start)
        }
    }

    /// The first day that is loaded from Atlas and Apple Health, a year before this month began.
    nonisolated static func loadedFrom(now: Date = .now, calendar: Calendar = .current) -> Date {
        let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
        return calendar.date(byAdding: .month, value: -12, to: month) ?? month
    }

    // MARK: - Private: fetch HK workouts

    private func fetchHKWorkouts() async -> [ProgressWorkout] {
        guard hk.isAvailable else { return [] }
        let rawWorkouts = await hk.fetchRawWorkouts(from: Self.loadedFrom(calendar: calendar))
        return rawWorkouts.map { workout in
            ProgressWorkout(
                id: workout.uuid,
                workoutType: hk.hkWorkoutTypeString(workout.workoutActivityType),
                workoutSubtype: nil,
                title: hk.hkWorkoutTitle(workout.workoutActivityType),
                startedAt: workout.startDate,
                endedAt: workout.endDate,
                durationSeconds: Int(workout.duration),
                appleHealthId: nil
            )
        }
    }

    // MARK: - Private: fetch Atlas-only workouts + sets from Supabase

    /// Nil when a request failed, which is different from having no workouts.
    private func fetchAtlasData(userId: UUID) async -> AtlasData? {
        do {
            var data = try await savedWorkouts(of: userId, from: Self.loadedFrom(calendar: calendar), to: nil)
            data.goals = try await Goals(account: userId, client: supabase).lifting().filter { data.exercises[$0.key] != nil }
            return data
        } catch {
            AppLogger.data.error("[Progress] Saved workouts failed to load: \(error)")
            ErrorMonitoring.capture(error, feature: "progress", operation: "load_workouts")
            return nil
        }
    }

    private func savedWorkouts(of account: UUID, from start: Date, to end: Date?) async throws -> AtlasData {
        SupabaseService.shared.logUserScopedQuery(table: "workouts", userId: account.atlasId)
        // Each page brings its workouts with every set. Asking for the sets by a list of workout IDs
        // stops at the server's row limit, and a year of IDs is too long for a URL.
        let rows: [ProgressWorkoutRow] = try await Pages.all(of: 100) { first, last in
            var query = supabase
                .from("workouts")
                .select("""
                id, user_id, workout_type, workout_subtype, title, started_at, ended_at, duration_seconds, apple_health_id, \
                run_details(distance_km, avg_pace_sec_per_km, avg_heart_rate, elevation_gain_m), \
                workout_sets(id, workout_id, exercise_id, set_number, weight_kg, weight_lb, reps, is_each_hand, created_at, \
                exercises(id, name, muscle_group))
                """)
                .eq("user_id", value: account.atlasId)
                .gte("started_at", value: start.formatted(.iso8601))
            if let end { query = query.lt("started_at", value: end.formatted(.iso8601)) }
            return try await query
                .order("started_at", ascending: false).order("id")
                .range(from: first, to: last)
                .execute()
                .value
        }
        let sets = rows.flatMap(\.workout_sets)
        return AtlasData(
            workouts: rows.compactMap { row in
                guard let started = Self.parseISO(row.started_at) else { return nil }
                return ProgressWorkout(id: row.id, workoutType: row.workout_type, workoutSubtype: row.workout_subtype, title: row.title,
                                       startedAt: started, endedAt: row.ended_at.flatMap(Self.parseISO),
                                       durationSeconds: row.duration_seconds, appleHealthId: row.apple_health_id)
            },
            runs: Dictionary(rows.compactMap { row in
                row.run_details.map {
                    (row.id, RunStats(distanceKm: $0.distance_km, avgPaceSecPerKm: $0.avg_pace_sec_per_km,
                                      avgHeartRate: $0.avg_heart_rate, elevationGainM: $0.elevation_gain_m))
                }
            }, uniquingKeysWith: { first, _ in first }),
            sets: sets,
            exercises: Dictionary(sets.compactMap(\.exercises).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        )
    }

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

    // MARK: - Strength Detail

    private func weightInPreferredUnit(fromLb lb: Double) -> Double {
        if UserPreferences.shared.weightUnit == "kg" {
            return WeightConversion.kg(fromLb: lb)
        }
        return lb
    }

    private func lbFromPreferredUnit(_ value: Double) -> Double {
        if UserPreferences.shared.weightUnit == "kg" {
            return WeightConversion.lb(fromKg: value)
        }
        return value
    }

    private func roundToNearestFive(_ value: Double) -> Double {
        (value / 5.0).rounded() * 5.0
    }

    private func nextMultipleOfFive(above value: Double) -> Double {
        (floor(value / 5.0) + 1) * 5.0
    }

    private func autoPredictedTargetWeightLb(bestWeightLb: Double, startWeightLb: Double) -> Double {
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

        // Use atlasWorkoutIds — these are the Supabase workout UUIDs that actually have sets.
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
    private func normalisedMuscleGroup(_ raw: String) -> String {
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
            AppLogger.data.info("[PRGoal] Goal saved — refreshing view")

            await refreshGoal(exerciseId: exerciseId, userId: userId)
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

    // MARK: - Running Detail
    // hkRunStats is populated by loadHKRunStats() — distance per workout UUID
    private(set) var hkRunStats: [UUID: (distanceKm: Double, avgPaceSecPerKm: Int?)] = [:]
    var isLoadingRunStats: Bool = false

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
            AppLogger.data.error("[RunGoal] modern upsert FAILED — FULL ERROR: \(error)")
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
            AppLogger.data.error("[RunGoal] save FAILED all paths — FULL ERROR: \(error)")
            return false
        }
    }

    func refreshRunGoals(userId: UUID) async {
        runningGoals = await fetchRunGoals(userId: userId)
    }

    // MARK: - Internal Helpers

    private func workoutsForCategory(_ category: ProgressCategory, weekOffset: Int) -> [ProgressWorkout] {
        let weekStart = weekStartForOffset(weekOffset)
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart

        return workouts.filter { workout in
            isWorkout(workout, in: category) && workout.startedAt >= weekStart && workout.startedAt < weekEnd
        }
    }

    private func weekVolume(for category: ProgressCategory, weekOffset: Int) -> Double {
        let weekWorkouts = workoutsForCategory(category, weekOffset: weekOffset)

        if category == .running {
            let distance = weekWorkouts.reduce(0.0) { partial, workout in
                partial + (runStats(for: workout.id)?.distanceKm ?? 0)
            }
            return distance > 0 ? distance : Double(weekWorkouts.count)
        }

        let ids = Set(weekWorkouts.map(\.id))
        let relevantSets = sets.filter { ids.contains($0.workout_id) }
        let volume = relevantSets.reduce(0.0) { partial, set in
            guard let weight = volumeWeightLb(for: set), let reps = set.reps else { return partial }
            return partial + (weight * Double(reps))
        }
        return volume > 0 ? volume : Double(relevantSets.count)
    }

    private func exerciseTrend(from weightedSets: [(set: ProgressSetRow, weightLb: Double)]) -> ProgressTrend {
        guard !weightedSets.isEmpty else { return .maintaining }

        var weeklyMax: [Date: Double] = [:]
        for item in weightedSets {
            guard let d = workoutDate(forWorkoutId: item.set.workout_id) else { continue }
            let ws = startOfWeek(for: d)
            weeklyMax[ws] = max(weeklyMax[ws] ?? 0, item.weightLb)
        }

        let weeks = weeklyMax.keys.sorted()
        guard weeks.count >= 2 else { return .maintaining }

        let half = max(1, weeks.count / 2)
        let firstWeeks = weeks.prefix(half)
        let lastWeeks = weeks.suffix(half)

        let firstAvg = firstWeeks.reduce(0.0) { $0 + (weeklyMax[$1] ?? 0) } / Double(firstWeeks.count)
        let lastAvg = lastWeeks.reduce(0.0) { $0 + (weeklyMax[$1] ?? 0) } / Double(lastWeeks.count)

        if firstAvg <= 0 { return .maintaining }
        let ratio = (lastAvg - firstAvg) / firstAvg
        if ratio > 0.03 { return .improving }
        if ratio < -0.03 { return .declining }
        return .maintaining
    }

    // MARK: - Public Sparkline Data (last N weeks, oldest → newest)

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

    /// Lifting split display: most-used subtypes this month (e.g. "Push · Pull · Legs")
    var liftSplitDisplay: String {
        let lifts = workouts(inMonth: Date()).filter { $0.workoutType == "lift" }
        var counts: [String: Int] = [:]
        for w in lifts {
            guard let sub = w.workoutSubtype, !sub.isEmpty else { continue }
            let label = sub.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
            counts[label, default: 0] += 1
        }
        let top = counts.sorted { $0.value > $1.value }.prefix(3).map(\.key)
        return top.isEmpty ? "Mixed" : top.joined(separator: " · ")
    }

    private func isWorkout(_ workout: ProgressWorkout, in category: ProgressCategory) -> Bool {
        switch category {
        case .running:
            return workout.workoutType == "run"
        case .weightTraining:
            return workout.workoutType == "lift"
        }
    }

    private func workoutDate(forWorkoutId workoutId: UUID) -> Date? {
        atlasWorkoutDates[workoutId] ?? workouts.first(where: { $0.id == workoutId })?.startedAt
    }

    private func weightLb(for set: ProgressSetRow) -> Double? {
        if let lb = set.weight_lb { return lb }
        if let kg = set.weight_kg { return WeightConversion.lb(fromKg: kg) }
        return nil
    }

    private func volumeWeightLb(for set: ProgressSetRow) -> Double? {
        guard let base = weightLb(for: set) else { return nil }
        return (set.is_each_hand ?? false) ? (base * 2.0) : base
    }

    private func weekStartForOffset(_ offset: Int) -> Date {
        let base = startOfWeek(for: Date())
        return calendar.date(byAdding: .day, value: offset * 7, to: base) ?? base
    }

    private func startOfWeek(for date: Date) -> Date {
        var cal = calendar
        cal.firstWeekday = 2 // Monday
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.date(from: comps) ?? cal.startOfDay(for: date)
    }

    private static func parseISO(_ value: String) -> Date? {
        if let full = isoFull.date(from: value) { return full }
        return isoBasic.date(from: value)
    }

    private static func dateString(_ date: Date) -> String {
        DateFormatter.cached("yyyy-MM-dd", timeZone: .current).string(from: date)
    }

    private func fetchRunGoals(userId: UUID) async -> [RunGoalType: RunGoal] {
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

private extension Date {
    func startOfMonth(using calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: self)
        return calendar.date(from: comps) ?? self
    }

    func endOfMonth(using calendar: Calendar = .current) -> Date {
        let start = startOfMonth(using: calendar)
        let next = calendar.date(byAdding: DateComponents(month: 1, day: 0), to: start) ?? start
        return calendar.date(byAdding: .second, value: -1, to: next) ?? next
    }
}
