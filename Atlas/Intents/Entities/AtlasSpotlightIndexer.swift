import OSLog
import AppIntents
import CoreSpotlight
import Foundation

/// Publishes Atlas content to the Spotlight semantic index.
///
/// `IndexedEntity`/`indexAppEntities` are iOS 18+, so this runs on every supported
/// OS — not just iOS 27. Only `IndexedEntityQuery` (system-requested repair) and
/// `OwnershipProvidingEntity` on the entity types themselves require iOS 27.
@MainActor
final class AtlasSpotlightIndexer {
    static let shared = AtlasSpotlightIndexer()

    nonisolated static let indexName = "AtlasSemanticContent"
    private static let lookbackDays = 90
    private static let batchSize = 100

    /// Every copy with this name writes to the same index. One for each job, because it can't be shared between threads.
    private nonisolated static func open() -> sending CSSearchableIndex { CSSearchableIndex(name: indexName) }
    private var reindexing: UUID?
    /// Changes when the index is cleared. Work that started earlier belongs to the account that left.
    private var generation = 0

    private init() {}

    func reindexAfterLaunchIfNeeded(userId: UUID) async {
        let version = Self.appVersion
        guard UserDefaults.standard.string(forKey: markerKey(userId: userId)) != version else { return }
        await reindexAll(userId: userId)
    }

    func reindexAll(userId: UUID) async {
        guard reindexing != userId else { return }
        reindexing = userId
        let started = generation
        defer { if reindexing == userId { reindexing = nil } }

        do {
            let since = Calendar.current.date(byAdding: .day, value: -Self.lookbackDays, to: Date()) ?? .distantPast
            async let exercises = AtlasEntityStore.fetchExercises()
            async let workouts = AtlasEntityStore.fetchWorkouts(since: since, limit: 500)
            async let meals = AtlasEntityStore.fetchMeals(since: since, limit: 1_000)
            let (exerciseEntities, workoutEntities, mealEntities) = try await (exercises, workouts, meals)

            try check(started)
            try await deleteAllEntityTypes()
            try await indexInBatches(exerciseEntities, started)
            try await indexInBatches(workoutEntities, started)
            try await indexInBatches(mealEntities, started)
            try check(started)

            // Only latch the version marker once something actually landed in the index.
            // A sign-in that races Supabase can return zero rows without throwing; marking
            // that as "indexed" would strand the user on an empty index until the next
            // app update.
            let indexedAnything = !exerciseEntities.isEmpty || !workoutEntities.isEmpty || !mealEntities.isEmpty
            if indexedAnything {
                UserDefaults.standard.set(Self.appVersion, forKey: markerKey(userId: userId))
            }
            AppLogger.intents.info("[Spotlight] Full reindex complete: \(exerciseEntities.count) exercises, \(workoutEntities.count) workouts, \(mealEntities.count) meals (marker \(indexedAnything ? "set" : "withheld — empty result"))")
        } catch {
            AppLogger.intents.error("[Spotlight] Full reindex failed: \(error)")
        }
    }

    func reindexRecentWorkouts(userId: UUID) async {
        let since = Calendar.current.date(byAdding: .day, value: -Self.lookbackDays, to: Date()) ?? .distantPast
        await index("workouts") { try await AtlasEntityStore.fetchWorkouts(since: since, limit: 500) }
    }

    func indexWorkout(id: UUID) async {
        await index("workout") { try await AtlasEntityStore.fetchWorkouts(ids: [id]) }
    }

    func indexMeal(id: UUID) async {
        await index("meal") { try await AtlasEntityStore.fetchMeals(ids: [id]) }
    }

    func indexExercise(_ exercise: Exercise) async {
        await index("exercise") { try await AtlasEntityStore.fetchExercises(ids: [exercise.id]) }
    }

    private func index<Entity: IndexedEntity>(_ label: String, _ fetch: () async throws -> [Entity]) async {
        let started = generation
        do {
            try await indexInBatches(fetch(), started)
        } catch {
            AppLogger.intents.error("[Spotlight] Indexing the \(label) failed: \(error)")
        }
    }

    private func check(_ started: Int) throws {
        guard started == generation else { throw CancellationError() }
    }

    func deleteWorkout(id: UUID) async {
        await deleteEntity(id: id, type: WorkoutEntity.self, label: "workout")
    }

    func deleteMeal(id: UUID) async {
        await deleteEntity(id: id, type: MealEntity.self, label: "meal")
    }

    func deleteAll(userId: UUID?) async {
        generation += 1
        await AtlasIntentDonations.deleteAll()
        do {
            try await Self.open().deleteAllSearchableItems()
            if let userId { UserDefaults.standard.removeObject(forKey: markerKey(userId: userId)) }
            AppLogger.intents.info("[Spotlight] Cleared Atlas semantic index")
        } catch {
            AppLogger.intents.error("[Spotlight] Failed to clear semantic index: \(error)")
        }
    }

    func indexExercises(_ entities: [ExerciseEntity]) async throws { try await indexInBatches(entities, generation) }
    func indexWorkouts(_ entities: [WorkoutEntity]) async throws { try await indexInBatches(entities, generation) }
    func indexMeals(_ entities: [MealEntity]) async throws { try await indexInBatches(entities, generation) }

    private func indexInBatches<Entity: IndexedEntity>(_ entities: [Entity], _ started: Int) async throws {
        for start in stride(from: 0, to: entities.count, by: Self.batchSize) {
            try check(started)
            try await Self.open().indexAppEntities(Array(entities[start..<min(start + Self.batchSize, entities.count)]))
        }
    }

    /// Projects and races. The whole group is replaced, so a removed one goes away.
    func index(_ items: [CSSearchableItem]) async {
        let started = generation
        do {
            try await Self.open().deleteSearchableItems(withDomainIdentifiers: ["athlete"])
            try check(started)
            try await Self.open().indexSearchableItems(items)
        } catch {
            AppLogger.intents.error("[Spotlight] Indexing projects and races failed: \(error)")
        }
    }

    private func deleteEntity<Entity: IndexedEntity>(id: Entity.ID, type: Entity.Type, label: String) async {
        do {
            try await Self.open().deleteAppEntities(identifiedBy: [id], ofType: type)
        } catch {
            AppLogger.intents.error("[Spotlight] Failed to delete \(label) \(String(describing: id)): \(error)")
        }
    }

    private func deleteAllEntityTypes() async throws {
        try await Self.open().deleteAppEntities(ofType: ExerciseEntity.self)
        try await Self.open().deleteAppEntities(ofType: WorkoutEntity.self)
        try await Self.open().deleteAppEntities(ofType: MealEntity.self)
    }

    private func markerKey(userId: UUID) -> String {
        "atlas.spotlight.indexed-version.\(userId.atlasId)"
    }

    private static var appVersion: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "\(short)-\(build)"
    }
}
