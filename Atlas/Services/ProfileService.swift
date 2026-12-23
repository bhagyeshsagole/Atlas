import OSLog
import Foundation
import Supabase

// MARK: - UserProfile

struct UserProfile: Codable {
    let id: UUID
    var display_name: String
    var height_cm: Double?
    var weight_kg: Double?
    var preferred_unit: String             // "lb" | "kg"
    var preferred_distance_unit: String?   // "km" | "mi" — nil treated as "km"
    var share_workouts: Bool?              // nil treated as private
    var share_meals: Bool?                 // nil treated as private
    var share_sleep: Bool?                 // nil treated as private
    var sharing_consent_at: String?         // nil until the user explicitly opts in/out
    let created_at: String
    let updated_at: String
}

// MARK: - ProfileService

@MainActor
@Observable
final class ProfileService {

    static let shared = ProfileService()

    private let supabase: SupabaseClient

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }

    var profile: UserProfile? = nil
    var isLoading: Bool = false
    var isSaving: Bool = false

    enum SaveError: LocalizedError {
        case noProfileReturned

        var errorDescription: String? {
            "Atlas couldn't confirm that your profile was saved. Please try again."
        }
    }

    // MARK: - Load

    func load(userId: UUID) async {
        isLoading = true
        defer { isLoading = false }
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "users", userId: userIdValue)
        do {
            let rows: [UserProfile] = try await supabase
                .from("users")
                .select()
                .eq("id", value: userIdValue)
                .limit(1)
                .execute()
                .value
            // A slow response must not bring back an account that has signed out.
            guard SupabaseService.shared.currentUserId == userIdValue else { return }
            profile = rows.first
            if let p = rows.first {
                UserPreferences.shared.load(from: p)
            }
        } catch {
            AppLogger.auth.error("[ProfileService] load failed: \(error)")
        }
    }

    func forget() {
        profile = nil
    }

    // MARK: - Save

    func save(
        userId: UUID,
        displayName: String,
        heightCm: Double?,
        weightKg: Double?,
        preferredUnit: String,
        preferredDistanceUnit: String = "km"
    ) async throws {
        isSaving = true
        defer { isSaving = false }

        struct ProfileUpsert: Encodable {
            let id: String
            let display_name: String
            let height_cm: Double?
            let weight_kg: Double?
            let preferred_unit: String
            let preferred_distance_unit: String
            let updated_at: String
        }

        let update = ProfileUpsert(
            id: userId.atlasId,
            display_name: displayName,
            height_cm: heightCm,
            weight_kg: weightKg,
            preferred_unit: preferredUnit,
            preferred_distance_unit: preferredDistanceUnit,
            updated_at: isoNow()
        )
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "users", userId: userIdValue)

        let rows: [UserProfile] = try await supabase
                .from("users")
                .upsert(update, onConflict: "id")
                .select()
                .execute()
                .value
        guard let saved = rows.first else { throw SaveError.noProfileReturned }
        profile = saved
        UserPreferences.shared.load(from: saved)
    }

    // MARK: - Sharing privacy

    /// Updates whether this user's workouts, meals, and sleep are visible to friends.
    /// Enforced server-side by RLS (20260715030000_mutual_social_widget_sharing.sql) —
    /// this just persists the flags and refreshes the local profile.
    func setSharing(
        userId: UUID,
        shareWorkouts: Bool,
        shareMeals: Bool,
        shareSleep: Bool
    ) async throws {
        struct SharingUpdate: Encodable {
            let share_workouts: Bool
            let share_meals: Bool
            let share_sleep: Bool
            let sharing_consent_at: String
            let updated_at: String
        }
        let timestamp = isoNow()
        let previous = profile
        // Optimistically reflect in the loaded profile so the toggles stay responsive.
        profile?.share_workouts = shareWorkouts
        profile?.share_meals = shareMeals
        profile?.share_sleep = shareSleep
        profile?.sharing_consent_at = timestamp
        do {
            try await supabase
                .from("users")
                .update(SharingUpdate(
                    share_workouts: shareWorkouts,
                    share_meals: shareMeals,
                    share_sleep: shareSleep,
                    sharing_consent_at: timestamp,
                    updated_at: timestamp
                ))
                .eq("id", value: userId.atlasId)
                .execute()
        } catch {
            profile = previous
            throw error
        }
    }

    private func isoNow() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }
}
