import Foundation

struct FriendWorkoutSessionSummary: Identifiable, Sendable {
    let id: UUID
    let routineTitle: String
    let startedAt: Date?
    let endedAt: Date
    let totalSets: Int
    let totalReps: Int
    let volumeKg: Double
}

// MARK: - Friend Detail RPC DTOs

struct FriendRecentSessionDTO: Decodable, Identifiable, Sendable {
    let sessionId: UUID
    let endedAt: Date
    let routineTitle: String
    let totalSets: Int
    let totalReps: Int
    let volumeKg: Double
    let detailText: String?

    var id: UUID { sessionId }

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case endedAt = "ended_at"
        case routineTitle = "routine_title"
        case totalSets = "total_sets"
        case totalReps = "total_reps"
        case volumeKg = "volume_kg"
        case detailText = "detail_text"
    }
}

struct FriendCompareDTO: Decodable, Sendable {
    let viewerId: UUID
    let friendId: UUID
    let viewerSessions: Int
    let friendSessions: Int
    let viewerSets: Int
    let friendSets: Int
    let viewerReps: Int
    let friendReps: Int
    let viewerVolumeKg: Double
    let friendVolumeKg: Double
    let viewerStreakDays: Int
    let friendStreakDays: Int
    let friendLastWorkoutAt: Date?

    enum CodingKeys: String, CodingKey {
        case viewerId = "viewer_id"
        case friendId = "friend_id"
        case viewerSessions = "viewer_sessions"
        case friendSessions = "friend_sessions"
        case viewerSets = "viewer_sets"
        case friendSets = "friend_sets"
        case viewerReps = "viewer_reps"
        case friendReps = "friend_reps"
        case viewerVolumeKg = "viewer_volume_kg"
        case friendVolumeKg = "friend_volume_kg"
        case viewerStreakDays = "viewer_streak_days"
        case friendStreakDays = "friend_streak_days"
        case friendLastWorkoutAt = "friend_last_workout_at"
    }
}

struct FriendWorkoutStats: Sendable {
    let sessionsTotal: Int
    let bestVolumeKg: Double
    let bestTotalReps: Int
    let bestTotalSets: Int
    let latestEndedAt: Date?
    let longestDurationSeconds: Double
}

struct FriendCompareSnapshot: Sendable {
    struct Side: Sendable {
        let userId: UUID
        let sessions7d: Int
        let sessions30d: Int
        let volume7d: Double
        let volume30d: Double
        let warmupVolume7d: Double
        let warmupVolume30d: Double
        let sets7d: Int
        let sets30d: Int
        let warmupSets7d: Int
        let warmupSets30d: Int
        let reps7d: Int
        let lastWorkoutAt: Date?
        let streakDays: Int
        let longestStreakDays: Int
        let topMuscles: [FriendMuscleStat]
    }

    let me: Side
    let friend: Side
    let generatedAt: Date
}

struct FriendMuscleStat: Sendable, Identifiable {
    var id: MuscleGroup { muscle }
    let muscle: MuscleGroup
    let sets: Int
}

// MARK: - RPC compare response

struct FriendCompareRPCResult: Decodable {
    let meSessions7d: Int
    let meVolume7dKg: Double
    let meSets7d: Int
    let meReps7d: Int
    let meSessions30d: Int
    let meVolume30dKg: Double
    let meSets30d: Int
    let meReps30d: Int
    let meSessionsAll: Int
    let meVolumeAllKg: Double
    let meSetsAll: Int
    let meRepsAll: Int
    let meCurrentStreak: Int
    let meBestStreak: Int
    let meLastWorkoutAt: Date?
    let friendSessions7d: Int
    let friendVolume7dKg: Double
    let friendSets7d: Int
    let friendReps7d: Int
    let friendSessions30d: Int
    let friendVolume30dKg: Double
    let friendSets30d: Int
    let friendReps30d: Int
    let friendSessionsAll: Int
    let friendVolumeAllKg: Double
    let friendSetsAll: Int
    let friendRepsAll: Int
    let friendCurrentStreak: Int
    let friendBestStreak: Int
    let friendLastWorkoutAt: Date?

    enum CodingKeys: String, CodingKey {
        case meSessions7d = "me_sessions_7d"
        case meVolume7dKg = "me_volume_7d_kg"
        case meSets7d = "me_sets_7d"
        case meReps7d = "me_reps_7d"
        case meSessions30d = "me_sessions_30d"
        case meVolume30dKg = "me_volume_30d_kg"
        case meSets30d = "me_sets_30d"
        case meReps30d = "me_reps_30d"
        case meSessionsAll = "me_sessions_all"
        case meVolumeAllKg = "me_volume_all_kg"
        case meSetsAll = "me_sets_all"
        case meRepsAll = "me_reps_all"
        case meCurrentStreak = "me_current_streak"
        case meBestStreak = "me_best_streak"
        case meLastWorkoutAt = "me_last_workout_at"
        case friendSessions7d = "friend_sessions_7d"
        case friendVolume7dKg = "friend_volume_7d_kg"
        case friendSets7d = "friend_sets_7d"
        case friendReps7d = "friend_reps_7d"
        case friendSessions30d = "friend_sessions_30d"
        case friendVolume30dKg = "friend_volume_30d_kg"
        case friendSets30d = "friend_sets_30d"
        case friendReps30d = "friend_reps_30d"
        case friendSessionsAll = "friend_sessions_all"
        case friendVolumeAllKg = "friend_volume_all_kg"
        case friendSetsAll = "friend_sets_all"
        case friendRepsAll = "friend_reps_all"
        case friendCurrentStreak = "friend_current_streak"
        case friendBestStreak = "friend_best_streak"
        case friendLastWorkoutAt = "friend_last_workout_at"
    }
}

// MARK: - Records

struct SessionRowRecord: Decodable {
    let session_id: UUID
    let user_id: UUID
    let routine_title: String
    let started_at: String?
    let ended_at: String
    let total_sets: Int
    let total_reps: Int
    let volume_kg: Double
}
