import Foundation

// MARK: - MuscleGroup

enum MuscleGroup: String, CaseIterable {
    case chest      = "chest"
    case back       = "back"
    case shoulders  = "shoulders"
    case biceps     = "biceps"
    case triceps    = "triceps"
    case quads      = "quads"
    case hamstrings = "hamstrings"
    case glutes     = "glutes"
    case calves     = "calves"
    case core       = "core"
    case fullBody   = "full_body"

    var display: String {
        switch self {
        case .chest:      return "Chest"
        case .back:       return "Back"
        case .shoulders:  return "Shoulders"
        case .biceps:     return "Biceps"
        case .triceps:    return "Triceps"
        case .quads:      return "Quads"
        case .hamstrings: return "Hamstrings"
        case .glutes:     return "Glutes"
        case .calves:     return "Calves"
        case .core:       return "Core"
        case .fullBody:   return "Full Body"
        }
    }

    /// Ordered list of raw string values for display (chest-first ordering).
    static let muscleGroups: [String] = [
        "chest",
        "back",
        "shoulders",
        "biceps",
        "triceps",
        "quads",
        "hamstrings",
        "glutes",
        "calves",
        "core",
        "full_body"
    ]
}

// MARK: - Exercise

struct Exercise: Codable, Identifiable, Hashable {
    let id: UUID
    let name: String
    let muscle_group: String
    let category: String
    let is_default: Bool
    let created_by: UUID?

    /// Title-cased display name for the muscle group (e.g. "full_body" → "Full Body").
    var muscleGroupDisplay: String {
        MuscleGroup(rawValue: muscle_group)?.display
            ?? muscle_group
                .split(separator: "_")
                .map { $0.prefix(1).uppercased() + $0.dropFirst() }
                .joined(separator: " ")
    }

    /// What people call this kind of exercise. The category is about how a set counts, so a thrown medicine ball is "bodyweight" there.
    var styleDisplay: String {
        let kind = ExerciseCatalog.kind(name)
        return kind == .strength ? categoryDisplay : kind.title
    }

    /// Title-cased display name for the category (e.g. "bodyweight" → "Bodyweight").
    var categoryDisplay: String {
        category
            .split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

// MARK: - WorkoutTemplate

struct WorkoutTemplate: Codable, Identifiable, Hashable {
    let id: UUID
    let user_id: UUID
    let name: String
    let workout_type: String
    let workout_subtype: String?
    let created_at: String   // ISO8601
    let updated_at: String

    init(id: UUID, user_id: UUID, name: String, workout_type: String,
         workout_subtype: String?, created_at: String, updated_at: String) {
        self.id = id; self.user_id = user_id; self.name = name
        self.workout_type = workout_type; self.workout_subtype = workout_subtype
        self.created_at = created_at; self.updated_at = updated_at
    }

    // Fallback decoder so null workout_type in DB doesn't drop the whole row
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id              = try c.decode(UUID.self,   forKey: .id)
        user_id         = try c.decode(UUID.self,   forKey: .user_id)
        name            = try c.decode(String.self, forKey: .name)
        workout_type    = (try? c.decode(String.self, forKey: .workout_type)) ?? "lift"
        workout_subtype = try? c.decode(String.self, forKey: .workout_subtype)
        created_at      = try c.decode(String.self, forKey: .created_at)
        updated_at      = try c.decode(String.self, forKey: .updated_at)
    }
}

// MARK: - TemplateExercise

struct TemplateExercise: Codable, Identifiable {
    let id: UUID
    let template_id: UUID
    let exercise_id: UUID
    let display_order: Int
    let default_sets: Int
}

// MARK: - TemplateDetail

/// Combined view model for a template with its exercises loaded and sorted by display_order.
struct TemplateDetail {
    let template: WorkoutTemplate
    let exercises: [(templateExercise: TemplateExercise, exercise: Exercise)]
}

struct TemplateGroup: Codable, Identifiable, Hashable {
    let id: UUID
    let user_id: UUID
    let name: String
    let created_at: String
    let updated_at: String
}

struct TemplateGroupItem: Codable, Identifiable, Hashable {
    let group_id: UUID
    let template_id: UUID
    let sort_order: Int

    var id: String { "\(group_id.uuidString)-\(template_id.uuidString)" }
}
