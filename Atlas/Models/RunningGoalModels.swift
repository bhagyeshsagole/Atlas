import Foundation

enum RunGoalType: String, Codable, CaseIterable, Identifiable {
    case distance           // weekly distance
    case monthlyDistance    // monthly distance
    case yearlyDistance     // yearly distance
    case duration           // weekly run time
    case pace               // target pace

    var id: String { rawValue }

    init?(dbValue: String) {
        switch dbValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "distance":           self = .distance
        case "monthly_distance":   self = .monthlyDistance
        case "yearly_distance":    self = .yearlyDistance
        case "duration", "time":   self = .duration
        case "pace", "speed":      self = .pace
        default:                   return nil
        }
    }

    var dbValue: String { rawValue }

    var legacyDbValue: String {
        switch self {
        case .distance:         return "distance"
        case .monthlyDistance:  return "monthly_distance"
        case .yearlyDistance:   return "yearly_distance"
        case .duration:         return "time"
        case .pace:             return "speed"
        }
    }
}

enum RunPaceBasis: String, Codable, CaseIterable, Identifiable {
    case distance
    case duration

    var id: String { rawValue }

    /// Backward-compatible parser for DB rows that may use legacy naming.
    init?(dbValue: String) {
        switch dbValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "distance":
            self = .distance
        case "duration", "time":
            self = .duration
        default:
            return nil
        }
    }

    var dbValue: String { rawValue }
}

struct RunGoal: Identifiable, Hashable {
    let id: UUID
    let type: RunGoalType
    let targetDistanceKm: Double?
    let targetDurationSeconds: Int?
    let targetPaceSecPerKm: Int?
    let paceBasis: RunPaceBasis?
    let paceBasisValue: Double?
}
