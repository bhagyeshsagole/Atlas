import OSLog
import Foundation
import Supabase

// MARK: - Models

struct CoachProfile: Codable {
    let id: String
    let full_name: String?
    let email: String
    let coach_code: Int?
}

// Result of the `lookup_coach_by_code` RPC — deliberately excludes email;
// the profiles table only allows reading a coach's email once a
// relationship exists (see AtlasCoach/supabase/migrations/008_profiles_rls_lockdown.sql).
struct CoachLookupResult: Codable {
    let id: String
    let full_name: String?
}

struct CoachConnection: Codable {
    let id: String
    let coach_id: String
    let athlete_id: String
    let status: String // "pending" | "active" | "paused" | "ended"
    let created_at: String
    var coach: CoachProfile?
}

// MARK: - CoachService

@MainActor
@Observable
final class CoachService {

    static let shared = CoachService()
    private let supabase: SupabaseClient

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }

    var connection: CoachConnection? = nil
    var isLoading = false
    var isSubmitting = false
    var errorMessage: String? = nil

    func forget() {
        connection = nil
        errorMessage = nil
    }

    // MARK: - Load

    func loadConnection(athleteId: UUID) async {
        isLoading = true
        defer { isLoading = false }
        do {
            let rows: [CoachConnection] = try await supabase
                .from("coach_athlete_relationships")
                .select("*, coach:profiles!coach_id(id, full_name, email, coach_code)")
                .eq("athlete_id", value: athleteId.atlasId)
                .neq("status", value: "ended")
                .limit(1)
                .execute()
                .value
            guard supabase.isSignedIn(as: athleteId) else { return }
            connection = rows.first
        } catch {
            AppLogger.auth.error("[CoachService] loadConnection failed: \(error)")
        }
    }

    // MARK: - Connect

    func connect(athleteId: UUID, coachCode: Int) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        do {
            guard let currentUser = supabase.auth.currentUser else {
                errorMessage = "Not signed in."
                return
            }

            // Ensure the athlete has a row in the shared profiles table. Leave an existing
            // row alone, because a coach can also be someone else's athlete.
            struct AthleteProfileUpsert: Encodable {
                let id: String
                let email: String
                let role: String
            }
            try await supabase
                .from("profiles")
                .upsert(
                    AthleteProfileUpsert(
                        id: athleteId.atlasId,
                        email: currentUser.email ?? "",
                        role: "athlete"
                    ),
                    onConflict: "id", ignoreDuplicates: true
                )
                .execute()

            // Look up coach by their 6-digit code via SECURITY DEFINER RPC —
            // there's no relationship yet, so the profiles table RLS
            // policies (relationship-scoped) don't apply to this lookup.
            struct CoachCodeLookup: Encodable { let p_coach_code: Int }
            let coaches: [CoachLookupResult] = try await supabase
                .rpc("lookup_coach_by_code", params: CoachCodeLookup(p_coach_code: coachCode))
                .execute()
                .value

            guard let coach = coaches.first else {
                errorMessage = "No coach found with code \(coachCode). Double-check the number."
                return
            }

            // Create a pending relationship, or ask again after an earlier one ended.
            struct RelationshipInsert: Encodable {
                let coach_id: String
                let athlete_id: String
                let status: String
            }
            try await supabase
                .from("coach_athlete_relationships")
                .upsert(RelationshipInsert(
                    coach_id: coach.id,
                    athlete_id: athleteId.atlasId,
                    status: "pending"
                ), onConflict: "coach_id,athlete_id")
                .execute()

            await loadConnection(athleteId: athleteId)
        } catch {
            errorMessage = "Connection failed. Please try again."
            AppLogger.auth.error("[CoachService] connect failed: \(error)")
        }
    }

    // MARK: - Disconnect

    func disconnect(athleteId: UUID) async {
        guard !isSubmitting else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        do {
            // Cancel pending requests
            try await supabase
                .from("coach_athlete_relationships")
                .delete()
                .eq("athlete_id", value: athleteId.atlasId)
                .eq("status", value: "pending")
                .execute()

            // End any active or paused connection
            struct StatusUpdate: Encodable { let status: String }
            try await supabase
                .from("coach_athlete_relationships")
                .update(StatusUpdate(status: "ended"))
                .eq("athlete_id", value: athleteId.atlasId)
                .in("status", values: ["active", "paused"])
                .execute()

            connection = nil
        } catch {
            AppLogger.auth.error("[CoachService] disconnect failed: \(error)")
        }
    }
}
