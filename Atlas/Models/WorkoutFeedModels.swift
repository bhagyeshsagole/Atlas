import Foundation

// MARK: - WorkoutFeedItem
// A single entry in the reverse-chronological activity feed.
// Source can be HealthKit (read-only) or Atlas (user-logged, in Supabase).

struct WorkoutFeedItem: Identifiable, Equatable, Hashable {

    enum Source {
        case healthKit
        case atlas
    }

    let id: UUID
    let workoutType: String        // "lift" | "run" | "swim" | "cycle" | "other"
    let workoutSubtype: String?
    let title: String
    let startedAt: Date
    let endedAt: Date?
    let durationSeconds: Int?
    let caloriesBurned: Double?
    let source: Source
    let runStats: RunStats?
    let liftStats: LiftStats?
    let notes: String?
    /// Set when an Atlas workout has been merged with a HealthKit workout (apple_health_id is non-nil)
    let appleHealthId: String?

    var isFromHealthKit: Bool { source == .healthKit }
    /// Atlas workout that also has HealthKit data attached
    var isMerged: Bool { source == .atlas && appleHealthId != nil }

    // HealthKit workouts can have Atlas context (exercises/sets) added to them
    var canAddContext: Bool { source == .healthKit }

    static func == (lhs: WorkoutFeedItem, rhs: WorkoutFeedItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

extension WorkoutFeedItem {
    /// A session as this phone saved it.
    @MainActor init(_ row: Tables.WorkoutRow, in history: History) {
        let meters = history.facts.first { $0.id == row.id }?.meters ?? 0, sets = history.sets.filter { $0.workout == row.id }
        let pace = meters > 0 ? row.seconds.map { Int(($0 / (meters / 1_000)).rounded()) } : nil
        self.init(id: row.id, workoutType: row.workoutType, workoutSubtype: row.workoutSubtype, title: row.title ?? WorkoutFeedService.defaultTitle(type: row.workoutType, subtype: row.workoutSubtype),
                  startedAt: row.startedAt, endedAt: row.endedAt, durationSeconds: row.durationSeconds, caloriesBurned: row.caloriesBurned, source: .atlas,
                  runStats: row.workoutType == "run" && meters > 0 ? RunStats(distanceKm: meters / 1_000, avgPaceSecPerKm: pace, avgHeartRate: nil, elevationGainM: nil) : nil,
                  liftStats: sets.isEmpty ? nil : LiftStats(exerciseCount: Set(sets.map(\.exercise)).count, totalSets: sets.count), notes: nil, appleHealthId: row.appleHealthId)
    }
}

struct RunStats: Hashable {
    let distanceKm: Double
    let avgPaceSecPerKm: Int?
    let avgHeartRate: Int?
    let elevationGainM: Double?
}

struct LiftStats: Hashable {
    let exerciseCount: Int
    let totalSets: Int
}

// MARK: - WorkoutFeedRow (Supabase decode — Atlas-only workouts)

struct WorkoutFeedRow: Decodable {
    let id: UUID
    let workout_type: String
    let workout_subtype: String?
    let title: String?
    let started_at: String
    let ended_at: String?
    let duration_seconds: Int?
    let calories_burned: Double?
    let notes: String?
}

/// Extended row that also includes apple_health_id for merge detection
struct WorkoutFeedRowFull: Decodable, Identifiable {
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
    let run_details: RunDetailsRow?
    let workout_sets: [WorkoutSetCountRow]
}

struct RunDetailsRow: Decodable {
    let distance_km: Double
    let avg_pace_sec_per_km: Int?
    let avg_heart_rate: Int?
    let elevation_gain_m: Double?
}

struct WorkoutSetCountRow: Decodable {
    let exercise_id: UUID
}
