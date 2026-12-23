import Foundation
import Supabase

/// The athlete's current running and strength goals. The newest goal of each kind counts.
struct Goals {
    let account: UUID
    let client: SupabaseClient

    struct Lift: Decodable, Identifiable, Hashable {
        let id: UUID
        let exercise_id: UUID
        let target_weight_lb: Double
        let target_reps: Int
        let starting_weight_lb: Double
        let started_at: String
        let achieved_at: String?
    }

    private struct Run: Decodable {
        let id: UUID
        let goal_type: String
        let target_distance_km: Double?
        let target_duration_seconds: Int?
        let target_pace_sec_per_km: Int?
        let pace_basis: String?
        let pace_basis_value: Double?
    }

    func running() async throws -> [RunGoalType: RunGoal] {
        let rows: [Run] = try await client.from("run_goals")
            .select("id, goal_type, target_distance_km, target_duration_seconds, target_pace_sec_per_km, pace_basis, pace_basis_value")
            .eq("user_id", value: account.atlasId)
            .order("updated_at", ascending: false)
            .execute().value
        let goals = rows.compactMap { row in
            RunGoalType(dbValue: row.goal_type).map { type in
                RunGoal(id: row.id, type: type, targetDistanceKm: row.target_distance_km,
                        targetDurationSeconds: row.target_duration_seconds, targetPaceSecPerKm: row.target_pace_sec_per_km,
                        paceBasis: row.pace_basis.flatMap(RunPaceBasis.init(dbValue:)), paceBasisValue: row.pace_basis_value)
            }
        }
        return Dictionary(goals.map { ($0.type, $0) }, uniquingKeysWith: { newest, _ in newest })
    }

    /// By exercise.
    func lifting() async throws -> [UUID: Lift] {
        let rows: [Lift] = try await client.from("pr_goals")
            .select("id, exercise_id, target_weight_lb, target_reps, starting_weight_lb, started_at, achieved_at")
            .eq("user_id", value: account.atlasId)
            .order("started_at", ascending: false)
            .execute().value
        return Dictionary(rows.map { ($0.exercise_id, $0) }, uniquingKeysWith: { newest, _ in newest })
    }
}
