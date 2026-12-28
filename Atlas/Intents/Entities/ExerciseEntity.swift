import AppIntents
import CoreSpotlight
import Foundation

struct ExerciseEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Exercise",
        numericFormat: "\(placeholder: .int) exercises"
    )
    static let defaultQuery = ExerciseEntityQuery()

    let id: UUID

    @Property(indexingKey: \.displayName)
    var name: String

    @Property
    var muscleGroup: String

    @Property
    var category: String

    @Property(indexingKey: \.contentDescription)
    var searchDescription: String

    @Property(indexingKey: \.keywords)
    var keywords: [String]

    let usageCount: Int
    let lastUsedAt: Date?

    init(
        id: UUID,
        name: String,
        muscleGroup: String,
        category: String,
        usageCount: Int = 0,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.usageCount = usageCount
        self.lastUsedAt = lastUsedAt
        self.name = name
        self.muscleGroup = muscleGroup
        self.category = category
        self.searchDescription = "\(name), \(muscleGroup), \(category) exercise"
        self.keywords = [name, muscleGroup, category, "workout", "exercise"]
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(muscleGroup)",
            image: .init(systemName: Self.iconName(for: category))
        )
    }

    private static func iconName(for category: String) -> String {
        switch category.lowercased() {
        case "bodyweight": return "figure.strengthtraining.traditional"
        case "machine": return "figure.strengthtraining.functional"
        case "cable": return "cable.connector"
        case "isolation": return "dumbbell"
        default: return "dumbbell.fill"
        }
    }
}

struct ExerciseEntityQuery: EntityStringQuery {
    func entities(for identifiers: [ExerciseEntity.ID]) async throws -> [ExerciseEntity] {
        let entities = try await EntityLookup.load {
            try await AtlasEntityStore.fetchExercises(ids: identifiers)
        }
        let byID = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }

    func entities(matching string: String) async throws -> [ExerciseEntity] {
        let entities = try await EntityLookup.load {
            try await AtlasEntityStore.fetchExercises()
        }
        return Array(AtlasEntityStore.fuzzyExerciseMatches(entities, query: string).prefix(20))
    }

    func suggestedEntities() async throws -> [ExerciseEntity] {
        await ExerciseSuggestions.ranked {
            try await AtlasEntityStore.fetchExercises()
        }
    }

}

@available(iOS 27, *)
extension ExerciseEntityQuery: IndexedEntityQuery {
    func reindexEntities(
        for identifiers: [ExerciseEntity.ID],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        let entities = try await entities(for: identifiers)
        try await AtlasSpotlightIndexer.shared.indexExercises(entities)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        let entities = try await EntityLookup.load {
            try await AtlasEntityStore.fetchExercises()
        }
        try await AtlasSpotlightIndexer.shared.indexExercises(entities)
    }
}
