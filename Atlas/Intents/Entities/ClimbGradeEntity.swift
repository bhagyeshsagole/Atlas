import AppIntents
import Foundation

/// A climbing grade, so it can appear as a spoken phrase parameter.
///
/// App Shortcut phrases only accept `AppEntity`/`AppEnum` parameters — a plain `String` is
/// rejected at metadata export — which is why "how many V3s" needs this type.
///
/// Values come from `ClimbingGradeSystem.grades` rather than from what the user has logged, so
/// you can ask about a grade you haven't sent yet and get "none so far" instead of a failure.
struct ClimbGradeEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Climbing Grade",
        numericFormat: "\(placeholder: .int) grades"
    )
    static let defaultQuery = ClimbGradeEntityQuery()

    /// `system:grade`, e.g. `v_scale:V3` — grades are only unique within a system.
    let id: String
    let grade: String
    let system: ClimbingGradeSystem

    init(grade: String, system: ClimbingGradeSystem) {
        self.id = "\(system.rawValue):\(grade)"
        self.grade = grade
        self.system = system
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(grade)",
            subtitle: "\(system.displayName)",
            image: .init(systemName: "figure.climbing")
        )
    }

    /// Every grade Atlas can log, across all four systems.
    static let all: [ClimbGradeEntity] = ClimbingGradeSystem.allCases.flatMap { system in
        system.grades.map { ClimbGradeEntity(grade: $0, system: system) }
    }
}

struct ClimbGradeEntityQuery: EntityStringQuery {
    func entities(for identifiers: [ClimbGradeEntity.ID]) async throws -> [ClimbGradeEntity] {
        let wanted = Set(identifiers)
        return ClimbGradeEntity.all.filter { wanted.contains($0.id) }
    }

    func entities(matching string: String) async throws -> [ClimbGradeEntity] {
        let query = ClimbingIntentDataService.normalizeGrade(string)
        guard !query.isEmpty else { return [] }
        // Exact grade first ("v3" → V3), then prefix matches ("v1" → V1, V10…).
        let exact = ClimbGradeEntity.all.filter {
            ClimbingIntentDataService.normalizeGrade($0.grade) == query
        }
        let prefixed = ClimbGradeEntity.all.filter {
            let normalized = ClimbingIntentDataService.normalizeGrade($0.grade)
            return normalized != query && normalized.hasPrefix(query)
        }
        return Array((exact + prefixed).prefix(20))
    }

    func suggestedEntities() async throws -> [ClimbGradeEntity] {
        // V-scale is the bouldering default; surface its common range rather than all
        // ~70 grades across four systems.
        ClimbGradeEntity.all
            .filter { $0.system == .vScale }
            .filter { ClimbingGradeSystem.vScale.grades.prefix(11).contains($0.grade) }
    }
}
