import Foundation
import Supabase
import PostgREST

struct FriendHistoryService {
    let client: SupabaseClient

    // Legacy list for calendar; keeps existing shape
    func listSessions(targetUserId: UUID, from: Date?, to: Date?, limit: Int = 200) async throws -> [FriendWorkoutSessionSummary] {
        try await fetchSessions(for: targetUserId, from: from, to: to, limit: limit)
    }

    // MARK: Friend Detail RPCs

    func fetchRecentSessions(friendId: UUID, limit: Int = 5, windowDays: Int = 28) async throws -> [FriendRecentSessionDTO] {
        struct Params: Encodable {
            let p_friend_id: UUID
            let p_limit: Int
            let p_window_days: Int
        }
        let params = Params(p_friend_id: friendId, p_limit: limit, p_window_days: windowDays)
        let rows: [FriendRecentSessionDTO] = try await client
            .rpc("get_friend_recent_sessions", params: params)
            .execute()
            .value
        return rows
    }

    func fetchCompare(friendId: UUID, windowDays: Int = 28) async throws -> FriendCompareDTO? {
        // Attempt current RPC signature (friend_uuid only)
        let viewerId = UUID()
        var firstError: Error?
        do {
            let rows: [FriendCompareRPCResult] = try await client
                .rpc("get_friend_compare", params: ["friend_uuid": friendId])
                .execute()
                .value
            if let first = rows.first {
                return mapCompare(from: first, viewerId: viewerId, friendId: friendId)
            }
        } catch {
            firstError = error
        }

        // Fallback to legacy signature (p_friend_id, p_window_days) returning FriendCompareDTO
        struct LegacyParams: Encodable {
            let p_friend_id: UUID
            let p_window_days: Int
        }
        let params = LegacyParams(p_friend_id: friendId, p_window_days: windowDays)
        do {
            let rows: [FriendCompareDTO] = try await client
                .rpc("get_friend_compare", params: params)
                .execute()
                .value
            return rows.first
        } catch {
            throw firstError ?? error
        }
    }

    private func mapCompare(from rpc: FriendCompareRPCResult, viewerId: UUID, friendId: UUID) -> FriendCompareDTO {
        FriendCompareDTO(
            viewerId: viewerId,
            friendId: friendId,
            viewerSessions: rpc.meSessions30d,
            friendSessions: rpc.friendSessions30d,
            viewerSets: rpc.meSets30d,
            friendSets: rpc.friendSets30d,
            viewerReps: rpc.meReps30d,
            friendReps: rpc.friendReps30d,
            viewerVolumeKg: rpc.meVolume30dKg,
            friendVolumeKg: rpc.friendVolume30dKg,
            viewerStreakDays: rpc.meCurrentStreak,
            friendStreakDays: rpc.friendCurrentStreak,
            friendLastWorkoutAt: rpc.friendLastWorkoutAt
        )
    }

    func compareSnapshot(meId: UUID, friendId: UUID, now: Date = Date(), lookbackDays: Int = 90) async throws -> FriendCompareSnapshot {
        let calendar = Calendar.current
        let start = calendar.date(byAdding: .day, value: -lookbackDays, to: now)
        async let mySessions = fetchSessions(for: meId, from: start, to: now, limit: 300)
        async let friendSessions = fetchSessions(for: friendId, from: start, to: now, limit: 300)

        let (mine, friends) = try await (mySessions, friendSessions)

        async let myExercises = fetchExercises(for: meId, sessionIds: mine.map { $0.id })
        async let friendExercises = fetchExercises(for: friendId, sessionIds: friends.map { $0.id })
        async let mySets = fetchSessionSets(for: meId, sessionIds: mine.map { $0.id })
        async let friendSets = fetchSessionSets(for: friendId, sessionIds: friends.map { $0.id })

        let (meExerciseMap, friendExerciseMap, mySetRows, friendSetRows) = try await (myExercises, friendExercises, mySets, friendSets)

        let meSide = summarize(userId: meId, sessions: mine, sets: mySetRows, exercises: meExerciseMap, now: now, calendar: calendar)
        let friendSide = summarize(userId: friendId, sessions: friends, sets: friendSetRows, exercises: friendExerciseMap, now: now, calendar: calendar)
        #if DEBUG
        print("[FRIEND_DETAIL] friend=\(friendId) sessionsFetched=\(friends.count) sessions7d=\(friendSide.sessions7d) sets7d=\(friendSide.sets7d) volume7d=\(Int(friendSide.volume7d))")
        #endif
        let snapshot = FriendCompareSnapshot(me: meSide, friend: friendSide, generatedAt: now)
        #if DEBUG
        print("[FRIEND_COMPARE] friend=\(friendId) meSessions7d=\(meSide.sessions7d) friendSessions7d=\(friendSide.sessions7d) friendSets7d=\(friendSide.sets7d) friendVolume7d=\(Int(friendSide.volume7d))")
        #endif
        return snapshot
    }

    func computeStats(from sessions: [FriendWorkoutSessionSummary]) -> FriendWorkoutStats {
        let sessionsTotal = sessions.count
        let bestVolume = sessions.map { $0.volumeKg }.max() ?? 0
        let bestReps = sessions.map { $0.totalReps }.max() ?? 0
        let bestSets = sessions.map { $0.totalSets }.max() ?? 0
        let latestEndedAt = sessions.map { $0.endedAt }.max()
        let longestDuration: Double = 0 // duration not stored in friend summaries
        return FriendWorkoutStats(
            sessionsTotal: sessionsTotal,
            bestVolumeKg: bestVolume,
            bestTotalReps: bestReps,
            bestTotalSets: bestSets,
            latestEndedAt: latestEndedAt,
            longestDurationSeconds: longestDuration
        )
    }

    private func fetchSessions(for userId: UUID, from: Date?, to: Date?, limit: Int) async throws -> [FriendWorkoutSessionSummary] {
        var builder: PostgrestFilterBuilder = client.database
            .from("workout_sessions")
            .select("id,routine_title,started_at,ended_at,total_sets,total_reps,total_volume_kg,deleted_at")
        builder = builder.eq("user_id", value: userId.uuidString)
        builder = builder.is("deleted_at", value: nil)

        if let from {
            builder = builder.gte("ended_at", value: AtlasDateFormatters.iso8601WithFractionalSeconds.string(from: from))
        }
        if let to {
            builder = builder.lte("ended_at", value: AtlasDateFormatters.iso8601WithFractionalSeconds.string(from: to))
        }

        let rows: [FriendSessionRow] = try await builder
            .order("ended_at", ascending: false)
            .limit(limit)
            .execute()
            .value

        let parsed = rows.compactMap { row -> FriendWorkoutSessionSummary? in
            guard let ended = parseDate(row.ended_at) else { return nil }
            return FriendWorkoutSessionSummary(
                id: row.id,
                routineTitle: row.routine_title,
                startedAt: parseDate(row.started_at),
                endedAt: ended,
                totalSets: row.total_sets,
                totalReps: row.total_reps,
                volumeKg: row.total_volume_kg
            )
        }
        let sorted = parsed.sorted { $0.endedAt > $1.endedAt }
        #if DEBUG
        print("[FRIENDS] listSessions target=\(userId) count=\(sorted.count)")
        #endif
        return sorted
    }

    private func fetchExercises(for userId: UUID, sessionIds: [UUID]) async throws -> [UUID: RemoteExerciseRow] {
        guard sessionIds.isEmpty == false else { return [:] }
        var all: [RemoteExerciseRow] = []
        let chunkSize = 80
        let chunks: [[UUID]] = stride(from: 0, to: sessionIds.count, by: chunkSize).map {
            Array(sessionIds[$0..<min($0 + chunkSize, sessionIds.count)])
        }
        for chunk in chunks {
            let filter = chunk.map { "session_id.eq.\($0.uuidString)" }.joined(separator: ",")
            let rows: [RemoteExerciseRow] = try await client.database
                .from("session_exercises")
                .select("id,session_id,user_id,exercise_name,sort_order,created_at,updated_at,deleted_at,local_id")
                .eq("user_id", value: userId.uuidString)
                .or(filter)
                .order("updated_at", ascending: true)
                .limit(500)
                .execute()
                .value
            all.append(contentsOf: rows)
        }
        return Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    }

    private func fetchSessionSets(for userId: UUID, sessionIds: [UUID]) async throws -> [RemoteSessionSetRow] {
        guard sessionIds.isEmpty == false else { return [] }
        var all: [RemoteSessionSetRow] = []
        let chunkSize = 80
        let chunks: [[UUID]] = stride(from: 0, to: sessionIds.count, by: chunkSize).map {
            Array(sessionIds[$0..<min($0 + chunkSize, sessionIds.count)])
        }
        for chunk in chunks {
            let filter = chunk.map { "session_id.eq.\($0.uuidString)" }.joined(separator: ",")
            let rows: [RemoteSessionSetRow] = try await client.database
                .from("session_sets")
                .select()
                .eq("user_id", value: userId.uuidString)
                .or(filter)
                .order("created_at", ascending: true)
                .limit(500)
                .execute()
                .value
            all.append(contentsOf: rows)
        }
        return all
    }

    private func summarize(
        userId: UUID,
        sessions: [FriendWorkoutSessionSummary],
        sets: [RemoteSessionSetRow],
        exercises: [UUID: RemoteExerciseRow],
        now: Date,
        calendar: Calendar
    ) -> FriendCompareSnapshot.Side {
        let start7d = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        let start30d = calendar.date(byAdding: .day, value: -30, to: now) ?? now
        let sessions7d = sessions.filter { $0.endedAt >= start7d && $0.endedAt <= now }
        let sessions30d = sessions.filter { $0.endedAt >= start30d && $0.endedAt <= now }
        let sessionMap = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })

        var volume7d: Double = 0
        var volume30d: Double = 0
        var warmupVolume7d: Double = 0
        var warmupVolume30d: Double = 0
        var sets7dTotal = 0
        var sets30dTotal = 0
        var warmupSets7d = 0
        var warmupSets30d = 0
        var reps7dTotal = 0
        var muscleMap: [MuscleGroup: Int] = [:]

        for set in sets {
            guard let session = sessionMap[set.sessionId] else { continue }
            let endedAt = session.endedAt
            let volume = set.weightKg * Double(set.reps)
            let isWarmup = set.isWarmup == true
            if endedAt >= start30d && endedAt <= now {
                sets30dTotal += 1
                volume30d += volume
                if isWarmup {
                    warmupSets30d += 1
                    warmupVolume30d += volume
                }
            }
            if endedAt >= start7d && endedAt <= now {
                sets7dTotal += 1
                reps7dTotal += Int(set.reps)
                volume7d += volume
                if isWarmup {
                    warmupSets7d += 1
                    warmupVolume7d += volume
                }
            }
            let exerciseName = exercises[set.exerciseId]?.exerciseName ?? "Unknown"
            let muscle = ExerciseClassifier.classify(exerciseName)
            muscleMap[muscle, default: 0] += 1
        }

        let lastWorkout = sessions.map { $0.endedAt }.max()
        let streaks = streakDays(sessions: sessions, calendar: calendar)
        let topMuscles = muscleMap
            .sorted { $0.value > $1.value }
            .prefix(3)
            .map { FriendMuscleStat(muscle: $0.key, sets: $0.value) }

        return FriendCompareSnapshot.Side(
            userId: userId,
            sessions7d: sessions7d.count,
            sessions30d: sessions30d.count,
            volume7d: volume7d,
            volume30d: volume30d,
            warmupVolume7d: warmupVolume7d,
            warmupVolume30d: warmupVolume30d,
            sets7d: sets7dTotal,
            sets30d: sets30dTotal,
            warmupSets7d: warmupSets7d,
            warmupSets30d: warmupSets30d,
            reps7d: reps7dTotal,
            lastWorkoutAt: lastWorkout,
            streakDays: streaks.current,
            longestStreakDays: streaks.longest,
            topMuscles: topMuscles
        )
    }

    private func streakDays(sessions: [FriendWorkoutSessionSummary], calendar: Calendar) -> (current: Int, longest: Int) {
        let days = sessions
            .map { calendar.startOfDay(for: $0.endedAt) }
            .sorted(by: >)
        guard let first = days.first else { return (0, 0) }
        var current = 1
        var longest = 1
        var streak = 1
        var previous = first
        for day in days.dropFirst() {
            let delta = calendar.dateComponents([.day], from: day, to: previous).day ?? 0
            if delta == 0 { continue }
            if delta == 1 {
                streak += 1
            } else {
                longest = max(longest, streak)
                streak = 1
            }
            previous = day
        }
        current = streak
        longest = max(longest, streak)
        return (current, longest)
    }
}

// MARK: - Records

private struct FriendSessionRow: Decodable {
    let id: UUID
    let routine_title: String
    let started_at: String?
    let ended_at: String?
    let total_sets: Int
    let total_reps: Int
    let total_volume_kg: Double
}

// MARK: - Date parsing

private func parseDate(_ string: String?) -> Date? {
    guard let string else { return nil }
    if let date = AtlasDateFormatters.iso8601WithFractionalSeconds.date(from: string) {
        return date
    }
    let fallback = ISO8601DateFormatter()
    return fallback.date(from: string)
}
