import Foundation

/// One line of the exercise list: something the server knows, or an entry of the library that nobody used yet.
struct ShelfItem: Identifiable, Hashable {
    let name: String
    let muscle: String
    let kind: CatalogExercise.Kind
    let equipment: Set<Equipment>
    let stored: Exercise?
    var id: String { stored.map(\.id.uuidString) ?? name }

    init(_ exercise: Exercise) {
        (name, muscle, stored) = (exercise.name, exercise.muscle_group, exercise)
        kind = ExerciseCatalog.kind(exercise.name)
        equipment = ExerciseCatalog[exercise.name]?.equipment ?? Movement(name: exercise.name, muscle: exercise.muscle_group, category: exercise.category).equipment
    }

    init(_ entry: CatalogExercise) { (name, muscle, kind, equipment, stored) = (entry.name, entry.muscle, entry.kind, entry.equipment, nil) }
}

/// The exercises someone can choose from, and the way a chosen one gets its row.
@MainActor
enum ExerciseShelf {
    /// The stored exercises and the rest of the library, each name once. A library entry that belongs on the server but isn't here stays out, because its ID is unknown.
    static func items(_ stored: [Exercise]) -> [ShelfItem] {
        let known = Set(stored.map { ExerciseName.key($0.name) })
        return (stored.map(ShelfItem.init) + ExerciseCatalog.all.filter { !$0.isStored && !known.contains(ExerciseName.key($0.name)) }.map(ShelfItem.init)).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// What this phone knows. Without a connection the exercises of the training log stand in for the list.
    static func stored(for account: UUID) -> [Exercise] {
        let loaded = ExerciseService.shared.exercises
        guard loaded.isEmpty, let stores = AthleteSession.shared.stores, stores.account == account else { return loaded }
        return stores.history.current.exercises.values.map { Exercise(id: $0.id, name: $0.name, muscle_group: $0.muscleGroup, category: $0.category, is_default: false, created_by: nil) }
    }

    /// The exercises for some names, in the same order. New ones join the library. Without a connection their rows wait on this phone.
    /// It throws when a name can't be looked up and may already exist.
    static func exercises(for wanted: [ExerciseLibrary.Wanted], account: UUID, library: ExerciseLibrary? = nil) async throws -> [Exercise] {
        let stored = stored(for: account)
        var known = Dictionary(stored.map { (ExerciseName.key($0.name), $0) }, uniquingKeysWith: { first, _ in first })
        let missing = wanted.filter { known[ExerciseName.key($0.name)] == nil }
        if !missing.isEmpty {
            do {
                for exercise in try await (library ?? ExerciseLibrary(account: account, client: SupabaseService.shared.client)).exercises(for: missing) { known[ExerciseName.key(exercise.name)] = exercise }
            } catch {
                guard let stores = AthleteSession.shared.stores, stores.account == account,
                      missing.allSatisfy({ ExerciseCatalog[$0.name].map { !$0.isStored } ?? !stored.isEmpty }) else { throw error }
                for item in missing where known[ExerciseName.key(item.name)] == nil {
                    let entry = ExerciseCatalog[item.name]
                    let exercise = Exercise(id: ExerciseLibrary.id(item.name, account), name: entry?.name ?? item.name.trimmed, muscle_group: entry?.muscle ?? MuscleGroup.stored(item.muscle ?? ""),
                                            category: entry?.category ?? "compound", is_default: false, created_by: account)
                    known[ExerciseName.key(item.name)] = exercise
                    stores.sync.save(Tables.ExerciseWrite(id: exercise.id, name: exercise.name, muscleGroup: exercise.muscle_group, category: exercise.category, isDefault: false, createdBy: account), in: Tables.exerciseWrites, id: exercise.id)
                }
            }
        }
        let found = wanted.compactMap { known[ExerciseName.key($0.name)] }
        await ExerciseService.shared.adopt(found)
        return found
    }

    /// The exercise behind a line of the list.
    static func exercise(for items: [ShelfItem], account: UUID) async throws -> [Exercise] {
        let made = try await exercises(for: items.filter { $0.stored == nil }.map { .init(name: $0.name, muscle: $0.muscle) }, account: account)
        var rest = made[...]
        return items.compactMap { $0.stored ?? rest.popFirst() }
    }
}

extension WorkoutLoggerService {
    /// Adds a planned session. Every exercise starts without sets and shows what was planned.
    func add(_ plan: RoutinePlan, for account: UUID) async throws {
        let found = try await ExerciseShelf.exercises(for: plan.items.map { .init(name: $0.name, muscle: $0.muscle) }, account: account)
        guard found.count == plan.items.count else { throw Problem.offline }
        add(Array(zip(found, plan.items.map(\.target))))
        // The session opens now. What was lifted last time appears when it has loaded.
        Task { await prefetchExerciseHistory(userId: account, exerciseIds: found.map(\.id)) }
    }

    /// Adds exercises at once, so the page shows them while their history still loads.
    func add(_ planned: [(Exercise, SetTarget?)]) {
        for (exercise, target) in planned where !exercises.contains(where: { $0.exercise.id == exercise.id }) {
            let logged = LoggedExercise(exercise: exercise, prefillSets: [])
            logged.target = target
            exercises.append(logged)
        }
        saveSnapshot()
    }

    /// Adds what someone said or wrote during the session, with the sets they already did. It returns what the logger has no field for, by set.
    @discardableResult
    func add(_ lifts: [AskWorkout.Lift], for account: UUID) async throws -> [UUID: SetDetails] {
        let found = try await ExerciseShelf.exercises(for: lifts.map { .init(name: $0.name, muscle: $0.muscle) }, account: account)
        guard found.count == lifts.count else { throw Problem.offline }
        var details: [UUID: SetDetails] = [:]
        for (exercise, lift) in zip(found, lifts) {
            if !exercises.contains(where: { $0.exercise.id == exercise.id }) { exercises.append(LoggedExercise(exercise: exercise, prefillSets: [])) }
            guard let logged = exercises.first(where: { $0.exercise.id == exercise.id }) else { continue }
            logged.sets += lift.sets.compactMap { set in
                guard set.isComplete else { return nil }
                let logged = LoggedSet(id: UUID(), weightText: set.kg.map { String((WeightConversion.lb(fromKg: $0) * 100).rounded() / 100) } ?? "", repsText: "\(set.reps ?? 0)", isWarmup: false, isEachHand: false)
                details[logged.id] = SetDetails(kind: set.reps == nil ? .timed : .normal, load: set.kg == nil ? .bodyweight : .external, rir: set.rir, seconds: set.seconds)
                return logged
            }
        }
        saveSnapshot()
        Task { await prefetchExerciseHistory(userId: account, exerciseIds: found.map(\.id)) }
        return details
    }
}
