import OSLog
import Foundation
import Supabase

// MARK: - ClimbingLoggerService
// @Observable state machine for one bouldering session.
// Created per session; not a singleton.

@MainActor
@Observable
final class ClimbingLoggerService {

    var sessionName: String = "Rock Climbing"
    var gradeSystem: ClimbingGradeSystem = .vScale
    var climbs: [ClimbAttempt] = []
    var startedAt: Date = Date()
    var elapsedSeconds: Int = 0
    var isSaving: Bool = false

    private var timerTask: Task<Void, Never>?
    private let supabase: SupabaseClient

    /// The draft keeps this ID, so a retry updates the session that an earlier try may have saved.
    let workoutId: UUID

    init(startedAt: Date = Date(), workoutId: UUID = UUID(), supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
        self.workoutId = workoutId
        self.startedAt = startedAt
        self.sessionName = Self.defaultSessionName(for: startedAt)
    }

    // MARK: - Timer

    func startTimer() {
        startTimer(at: Date())
    }

    func startTimer(at start: Date) {
        startedAt = start
        timerTask?.cancel()
        elapsedSeconds = Int(Date().timeIntervalSince(start))
        timerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self else { return }
                self.elapsedSeconds = Int(Date().timeIntervalSince(start))
            }
        }
    }

    func stopTimer() {
        timerTask?.cancel()
        timerTask = nil
    }

    var elapsedFormatted: String {
        let h = elapsedSeconds / 3600
        let m = (elapsedSeconds % 3600) / 60
        let s = elapsedSeconds % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }

    // MARK: - Log Operations

    func logClimb(grade: String, color: String? = nil, attempts: Int, result: ClimbResult) {
        let displayGrade = color.map { "\(grade) · \($0)" } ?? grade
        let attempt = ClimbAttempt(
            gradeSystem: gradeSystem,
            grade: displayGrade,
            attempts: attempts,
            result: result
        )
        climbs.append(attempt)
    }

    func deleteClimb(id: UUID) {
        climbs.removeAll { $0.id == id }
    }

    // MARK: - Computed Stats

    var totalSends: Int { climbs.filter { $0.result != .project }.count }
    var totalAttempts: Int { climbs.reduce(0) { $0 + $1.attempts } }

    var topGrade: String? {
        let sends = climbs.filter { $0.result != .project }
        // A session can mix systems, which have no common scale. The most used one decides.
        let system = Dictionary(grouping: sends, by: \.gradeSystem)
            .max { ($0.value.count, $1.key.rawValue) < ($1.value.count, $0.key.rawValue) }?.key
        guard let system else { return nil }
        return sends.filter { $0.gradeSystem == system }
            .max { (system.rank(of: $0.grade) ?? -1) < (system.rank(of: $1.grade) ?? -1) }?.grade
    }

    // MARK: - Save

    func saveSession(userId: UUID) async throws -> UUID {
        isSaving = true
        defer { isSaving = false }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        // 1. Insert workout row (iso still used for climbing_logs timestamps) (same field types as WorkoutLoggerService to avoid encoding issues)
        struct WorkoutInsert: Encodable {
            let id: UUID
            let user_id: String
            let workout_type: String
            let workout_subtype: String?
            let title: String?
            let started_at: Date
            let ended_at: Date
            let duration_seconds: Int
        }

        let endedAt = Date()
        let row = WorkoutInsert(
            id: workoutId,
            user_id: userId.atlasId,
            workout_type: "climb",
            workout_subtype: nil,
            title: sessionName,
            started_at: startedAt,
            ended_at: endedAt,
            duration_seconds: elapsedSeconds
        )
        try await supabase.from("workouts").upsert(row, onConflict: "id").execute()
        // An earlier try may have saved a climb that was removed since.
        try await supabase.from("climbing_logs").delete().eq("workout_id", value: workoutId).execute()

        // 2. Insert climbing logs
        if !climbs.isEmpty {
            let logs: [ClimbingLogInsert] = climbs.map { climb in
                ClimbingLogInsert(
                    id: climb.id.atlasId,
                    workout_id: workoutId.atlasId,
                    user_id: userId.atlasId,
                    grade_system: climb.gradeSystem.rawValue,
                    grade: climb.grade,
                    attempts: climb.attempts,
                    result: climb.result.rawValue,
                    logged_at: iso.string(from: climb.loggedAt)
                )
            }
            try await supabase.from("climbing_logs").upsert(logs, onConflict: "id").execute()
        }

        stopTimer()
        AppLogger.workout.info("[Climbing] Saved session \(self.workoutId) with \(self.climbs.count) climbs")
        return workoutId
    }

    private static func defaultSessionName(for date: Date) -> String {
        let hour = Calendar.current.component(.hour, from: date)
        switch hour {
        case 5..<12: return "Morning Rock Climb"
        case 12..<17: return "Afternoon Rock Climb"
        case 17..<22: return "Evening Rock Climb"
        default: return "Night Rock Climb"
        }
    }
}
