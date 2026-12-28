import AppIntents
import CoreSpotlight
import Foundation

struct MealEntity: AppEntity, IndexedEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(
        name: "Meal",
        numericFormat: "\(placeholder: .int) meals"
    )
    static let defaultQuery = MealEntityQuery()

    let id: UUID

    @Property(indexingKey: \.displayName)
    var description: String

    @Property
    var mealType: String

    @Property(indexingKey: \.contentCreationDate)
    var date: Date

    @Property
    var calories: Int

    @Property
    var proteinG: Double

    @Property
    var carbsG: Double

    @Property
    var fatG: Double

    @Property
    var fiberG: Double

    @Property(indexingKey: \.contentDescription)
    var searchDescription: String

    @Property(indexingKey: \.keywords)
    var keywords: [String]

    init(
        id: UUID,
        description: String,
        mealType: String,
        date: Date,
        calories: Int,
        proteinG: Double,
        carbsG: Double,
        fatG: Double,
        fiberG: Double
    ) {
        self.id = id
        self.description = description
        self.mealType = mealType
        self.date = date
        self.calories = calories
        self.proteinG = proteinG
        self.carbsG = carbsG
        self.fatG = fatG
        self.fiberG = fiberG
        self.searchDescription = "\(mealType) on \(date.formatted(date: .long, time: .shortened)): \(description). \(calories) kcal, \(Int(proteinG.rounded())) grams protein, \(Int(carbsG.rounded())) grams carbs, \(Int(fatG.rounded())) grams fat, \(Int(fiberG.rounded())) grams fiber."
        self.keywords = [description, mealType, "meal", "food", "nutrition"]
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(description)",
            subtitle: "\(mealType) · \(date.formatted(.relative(presentation: .named)))",
            image: .init(systemName: "fork.knife")
        )
    }
}

@available(iOS 27, *)
extension MealEntity: OwnershipProvidingEntity {
    var ownership: EntityOwnership { [] }
}

struct MealEntityQuery: EntityStringQuery {
    func entities(for identifiers: [MealEntity.ID]) async throws -> [MealEntity] {
        let entities = try await EntityLookup.load { try await AtlasEntityStore.fetchMeals(ids: identifiers) }
        let byID = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }

    func entities(matching string: String) async throws -> [MealEntity] {
        let meals = try await EntityLookup.load { try await AtlasEntityStore.fetchMeals(limit: 100) }
        return meals.filter {
            AtlasEntityStore.textMatches(string, fields: [$0.description, $0.mealType, $0.searchDescription])
        }
    }

    func suggestedEntities() async throws -> [MealEntity] {
        await EntityLookup.suggest { try await AtlasEntityStore.fetchMeals(limit: 20) }
    }

}

@available(iOS 27, *)
extension MealEntityQuery: IndexedEntityQuery {
    func reindexEntities(
        for identifiers: [MealEntity.ID],
        indexDescription: CSSearchableIndexDescription
    ) async throws {
        let entities = try await entities(for: identifiers)
        try await AtlasSpotlightIndexer.shared.indexMeals(entities)
    }

    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        let since = Calendar.current.date(byAdding: .day, value: -90, to: Date()) ?? .distantPast
        let entities = try await EntityLookup.load { try await AtlasEntityStore.fetchMeals(since: since, limit: 1_000) }
        try await AtlasSpotlightIndexer.shared.indexMeals(entities)
    }
}
