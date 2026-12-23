import Foundation

// MARK: - ClimbingGradeSystem

enum ClimbingGradeSystem: String, Codable, CaseIterable, Identifiable {
    case vScale = "v_scale"
    case font   = "font"
    case yds    = "yds"
    case color  = "color"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .vScale: return "V-Scale"
        case .font:   return "Font"
        case .yds:    return "YDS"
        case .color:  return "Color"
        }
    }

    var grades: [String] {
        switch self {
        case .vScale:
            return ["VB", "V0", "V1", "V2", "V3", "V4", "V5", "V6", "V7",
                    "V8", "V9", "V10", "V11", "V12", "V13", "V14", "V15", "V16", "V17"]
        case .font:
            return ["3", "4", "4+", "5", "5+", "6A", "6A+", "6B", "6B+",
                    "6C", "6C+", "7A", "7A+", "7B", "7B+", "7C", "7C+",
                    "8A", "8A+", "8B", "8B+", "8C", "8C+", "9A"]
        case .yds:
            return ["5.5", "5.6", "5.7", "5.8", "5.9",
                    "5.10a", "5.10b", "5.10c", "5.10d",
                    "5.11a", "5.11b", "5.11c", "5.11d",
                    "5.12a", "5.12b", "5.12c", "5.12d",
                    "5.13a", "5.13b", "5.13c", "5.13d",
                    "5.14a", "5.14b", "5.14c", "5.14d",
                    "5.15a", "5.15b", "5.15c", "5.15d"]
        case .color:
            return ["White", "Yellow", "Orange", "Green", "Blue",
                    "Red", "Purple", "Brown", "Black", "Pink"]
        }
    }

    /// A climb can be saved with its hold color after the grade. Every grade is one word, so this is the first word.
    static func baseGrade(_ grade: String) -> String {
        grade.split(separator: " ", maxSplits: 1).first.map(String.init) ?? grade
    }

    /// Color grades are different in each gym, so a higher position isn't a harder climb.
    var isScale: Bool { self != .color }

    /// The position in this system's list, where V10 is above V9 and 7A is above 6C.
    func rank(of grade: String) -> Int? {
        let grade = Self.baseGrade(grade)
        return grades.firstIndex { $0.caseInsensitiveCompare(grade) == .orderedSame }
    }

    var defaultGradeIndex: Int {
        switch self {
        case .vScale: return 4  // V3
        case .font:   return 6  // 6B
        case .yds:    return 4  // 5.9
        case .color:  return 3  // Green
        }
    }
}

// MARK: - ClimbResult

enum ClimbResult: String, Codable, CaseIterable, Identifiable {
    case project = "project"
    case send    = "send"
    case flash   = "flash"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .project: return "Project"
        case .send:    return "Send"
        case .flash:   return "Flash"
        }
    }

    var icon: String {
        switch self {
        case .project: return "xmark.circle"
        case .send:    return "checkmark.circle.fill"
        case .flash:   return "bolt.circle.fill"
        }
    }
}

// MARK: - ClimbAttempt

struct ClimbAttempt: Codable, Identifiable {
    var id: UUID = UUID()
    var gradeSystem: ClimbingGradeSystem
    var grade: String
    var attempts: Int
    var result: ClimbResult
    var loggedAt: Date = Date()

    var rawGrade: String { ClimbingGradeSystem.baseGrade(grade) }

    var routeColor: String? {
        let parts = grade.components(separatedBy: " · ")
        return parts.count > 1 ? parts[1] : nil
    }

    var displayGrade: String { grade }
}

// MARK: - Supabase insert structs

struct ClimbingLogInsert: Encodable {
    let id: String
    let workout_id: String
    let user_id: String
    let grade_system: String
    let grade: String
    let attempts: Int
    let result: String
    let logged_at: String
}
