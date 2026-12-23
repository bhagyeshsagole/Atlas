import SwiftUI

// MARK: - WorkoutTrackType

enum WorkoutTrackType: String, Codable, CaseIterable, Identifiable {
    case strength     = "lift"
    case running      = "run"
    case swimming     = "swim"
    case cycling      = "cycling"
    case rockClimbing = "climb"
    case yoga         = "yoga"
    case hiit         = "hiit"
    case walking      = "walk"
    case stretching   = "stretch"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .strength:     return "Strength"
        case .running:      return "Running"
        case .swimming:     return "Swimming"
        case .cycling:      return "Cycling"
        case .rockClimbing: return "Rock Climbing"
        case .yoga:         return "Yoga"
        case .hiit:         return "HIIT"
        case .walking:      return "Walking"
        case .stretching:   return "Stretching"
        }
    }

    var icon: String {
        switch self {
        case .strength:     return "dumbbell.fill"
        case .running:      return "figure.run"
        case .swimming:     return "figure.pool.swim"
        case .cycling:      return "figure.outdoor.cycle"
        case .rockClimbing: return "figure.climbing"
        case .yoga:         return "figure.mind.and.body"
        case .hiit:         return "bolt.fill"
        case .walking:      return "figure.walk"
        case .stretching:   return "figure.flexibility"
        }
    }

    var color: Color {
        switch self {
        case .strength:     return Color(hex: "30D158")
        case .running:      return Color(hex: "0A84FF")
        case .swimming:     return Color(hex: "64D2FF")
        case .cycling:      return Color(hex: "32ADE6")
        case .rockClimbing: return Color(hex: "C8A97E")
        case .yoga:         return Color(hex: "BF5AF2")
        case .hiit:         return Color(hex: "FF375F")
        case .walking:      return Color(hex: "5AC8FA")
        case .stretching:   return Color(hex: "BF5AF2")
        }
    }
}

// MARK: - TrackedWorkoutEntry

struct TrackedWorkoutEntry: Codable, Identifiable {
    var id: UUID
    var type: WorkoutTrackType
    var weeklyTarget: Int

    init(id: UUID = UUID(), type: WorkoutTrackType, weeklyTarget: Int) {
        self.id = id
        self.type = type
        self.weeklyTarget = weeklyTarget
    }
}
