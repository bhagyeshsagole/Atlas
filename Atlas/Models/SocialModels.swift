import Foundation

// MARK: - Username

struct AtlasUsername: Codable, Equatable {
    let user_id: String
    let username: String
    let set_at: String
}

// MARK: - Friendship

struct Friendship: Codable, Identifiable, Equatable {
    let id: String
    let from_user: String
    let to_user: String
    let status: FriendshipStatus
    let created_at: String
    var profile: FriendProfile?      // joined

    enum FriendshipStatus: String, Codable {
        case pending, accepted, declined
    }
}

struct FriendProfile: Codable, Identifiable, Equatable {
    let id: String
    let username: String?
    let display_name: String?
    let email: String?
    let streak: Int?

    var displayTitle: String {
        Self.cleanDisplayName(display_name)
            ?? Self.cleanDisplayName(username)
            ?? Self.cleanDisplayName(email)
            ?? "Unknown"
    }
    var initial: String {
        String((username ?? display_name ?? email ?? "?").prefix(1)).uppercased()
    }

    private static func cleanDisplayName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withoutHandle = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
        guard let first = withoutHandle.first else { return nil }
        return String(first).uppercased() + String(withoutHandle.dropFirst())
    }
}

// MARK: - Social Share

struct SocialShare: Codable, Identifiable, Equatable {
    let id: String
    let from_user_id: String
    let to_user_id: String
    let share_type: ShareType
    let payload: SharePayload
    let message: String?
    let status: ShareStatus
    let created_at: String
    var sender: FriendProfile?

    enum ShareType: String, Codable {
        case workout, template, nutrition
    }
    enum ShareStatus: String, Codable {
        case pending, accepted, declined
    }
}

// MARK: - Share Payloads

enum SharePayload: Codable, Equatable {
    case workout(WorkoutSharePayload)
    case template(TemplateSharePayload)
    case nutrition(NutritionSharePayload)

    // Custom coding to/from the social_shares.payload JSONB column
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let w = try? container.decode(WorkoutSharePayload.self), !w.exercises.isEmpty {
            self = .workout(w); return
        }
        if let t = try? container.decode(TemplateSharePayload.self), !t.exercises.isEmpty {
            self = .template(t); return
        }
        let n = try container.decode(NutritionSharePayload.self)
        self = .nutrition(n)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .workout(let w):    try container.encode(w)
        case .template(let t):  try container.encode(t)
        case .nutrition(let n): try container.encode(n)
        }
    }
}

struct WorkoutSharePayload: Codable, Equatable {
    let title: String?
    let workout_type: String
    let started_at: String
    let duration_seconds: Int?
    var exercises: [ShareExercise]

    struct ShareExercise: Codable, Identifiable, Equatable {
        var id: String = UUID().uuidString
        let name: String
        let muscle_group: String?
        var sets: [ShareSet]

        struct ShareSet: Codable, Identifiable, Equatable {
            var id: String = UUID().uuidString
            let set_number: Int
            var weight_lb: Double?
            var weight_kg: Double?
            var reps: Int?
            let is_warmup: Bool
            let is_each_hand: Bool
        }
    }
}

struct TemplateSharePayload: Codable, Equatable {
    var name: String
    var workout_type: String
    var exercises: [ShareTemplateExercise]

    struct ShareTemplateExercise: Codable, Identifiable, Equatable {
        var id: String = UUID().uuidString
        let exercise_name: String
        let muscle_group: String?
        let category: String?
        var default_sets: Int
    }
}

struct NutritionSharePayload: Codable, Equatable {
    var description: String
    var meal_type: String
    var date: String          // ISO8601 date string
    var calories: Int?
    var protein_g: Double?
    var carbs_g: Double?
    var fat_g: Double?
    var fiber_g: Double?
}

// MARK: - Friend stats (for FriendProfileView)

struct FriendWorkout: Codable, Identifiable {
    let id: String
    let title: String?
    let workout_type: String
    let started_at: String
    let duration_seconds: Int?
}

struct FriendWorkoutSet: Codable, Identifiable {
    var id: String { "\(exercise_name)-\(set_number)" }
    let exercise_name: String
    let set_number: Int
    let weight_lb: Double?
    let reps: Int?
    let is_warmup: Bool
}

struct FriendFoodLog: Codable, Identifiable {
    let id: String
    let description: String
    let meal_type: String
    let calories: Int?
    let protein_g: Double?
    let carbs_g: Double?
    let fat_g: Double?
    let logged_at: String
}

struct FriendHealthMetric: Codable {
    let date: String
    let sleep_hours: Double?
    let resting_heart_rate: Double?
    let hrv_ms: Double?
}
