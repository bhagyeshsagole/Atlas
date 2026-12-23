import Foundation
import Supabase

/// What a friend shares. Each list throws when it can't be loaded. An empty list can also mean that one of the
/// two doesn't share it, which `sharing` tells apart.
struct FriendDetail {
    let friend: String
    let client: SupabaseClient

    struct Sharing: Equatable {
        let workouts: Bool
        let meals: Bool
        let sleep: Bool
    }

    /// What both people share. Each sees only what they show themselves.
    func sharing() async throws -> Sharing {
        async let workouts = isShared("workouts")
        async let meals = isShared("meals")
        async let sleep = isShared("sleep")
        return try await Sharing(workouts: workouts, meals: meals, sleep: sleep)
    }

    private func isShared(_ category: String) async throws -> Bool {
        try await client.rpc("mutually_shares", params: ["target": friend, "category": category]).execute().value
    }

    func workouts() async throws -> [FriendWorkout] {
        let rows: [FriendWorkout] = try await client.from("workouts")
            .select("id, title, workout_type, started_at, duration_seconds")
            .eq("user_id", value: friend)
            .order("started_at", ascending: false)
            .limit(30)
            .execute().value
        return rows
    }

    /// Everything one workout holds. The name of an exercise that the friend created stays private.
    func workout(_ id: UUID) async throws -> WorkoutDetails.Workout? {
        guard let account = UUID(uuidString: friend) else { return nil }
        return try await WorkoutDetails(account: account, client: client).workout(id)
    }

    /// The last seven days.
    func meals(now: Date = .now) async throws -> [FriendFoodLog] {
        let rows: [FriendFoodLog] = try await client.from("food_logs")
            .select("id, description, meal_type, calories, protein_g, carbs_g, fat_g, logged_at")
            .eq("user_id", value: friend)
            .gte("logged_at", value: now.addingTimeInterval(-7 * 86_400).formatted(.iso8601))
            .order("logged_at", ascending: false)
            .limit(50)
            .execute().value
        return rows
    }

    /// The last seven nights that have a value. Heart rate and HRV are never shared, so those stay nil.
    func sleep() async throws -> [FriendHealthMetric] {
        try await client.rpc("friend_sleep", params: ["target": friend]).execute().value
    }
}
