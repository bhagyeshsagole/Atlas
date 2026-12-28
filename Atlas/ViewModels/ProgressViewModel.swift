import Foundation
import HealthKit
import OSLog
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

struct ProgressWorkoutRow: Decodable, Identifiable {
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

struct ProgressSetRow: Decodable {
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

struct ProgressExerciseRow: Decodable {
    let id: UUID
    let name: String
    let muscle_group: String
}

struct ProgressRunGoalLegacyRow: Decodable {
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
    var hasLoaded = false
    var lastAtlas: AtlasData?
    var savedSetCount: Int { sets.count }

    struct AtlasData {
        var workouts: [ProgressWorkout] = []
        var runs: [UUID: RunStats] = [:]
        var sets: [ProgressSetRow] = []
        var exercises: [UUID: ProgressExerciseRow] = [:]
        var goals: [UUID: Goals.Lift] = [:]
    }

    // workouts = HK workouts (calendar + run summary) + Atlas lifts (strength progress)
    private(set) var workouts: [ProgressWorkout] = []
    // HK workouts cached per month for the calendar (month start → items)
    var openedMonths: [Date: (health: [ProgressWorkout], atlas: AtlasData)] = [:]
    /// Older months whose saved workouts didn't load. Opening the month again tries once more.
    private(set) var failedMonths: Set<Date> = []
    var lastHealth: [ProgressWorkout] = []

    var savedRuns: [UUID: RunStats] = [:]
    var sets: [ProgressSetRow] = []
    var exercisesById: [UUID: ProgressExerciseRow] = [:]
    var goalsByExerciseId: [UUID: Goals.Lift] = [:]
    var runningGoals: [RunGoalType: RunGoal] = [:]
    // Supabase workout IDs that have sets (atlas-only + hk-linked with context)
    var atlasWorkoutIds: Set<UUID> = []
    // Date lookup by Supabase workout ID (needed for HK-linked context workouts)
    var atlasWorkoutDates: [UUID: Date] = [:]

    /// One distance for each run in Apple Health. `loadHKRunStats` fills it when the running page opens.
    var hkRunStats: [UUID: (distanceKm: Double, avgPaceSecPerKm: Int?)] = [:]
    var isLoadingRunStats: Bool = false

    let supabase: SupabaseClient
    let hk = HealthKitService.shared
    let calendar = Calendar.current

    init(supabase: SupabaseClient = SupabaseService.shared.client) { self.supabase = supabase }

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
    func combine() {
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

    func fetchHKWorkouts() async -> [ProgressWorkout] {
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
    func fetchAtlasData(userId: UUID) async -> AtlasData? {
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

    func savedWorkouts(of account: UUID, from start: Date, to end: Date?) async throws -> AtlasData {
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
}
