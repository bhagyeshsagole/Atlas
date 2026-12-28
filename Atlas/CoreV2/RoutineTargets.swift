import Foundation

/// The planned sets and reps of the routines on this phone. The server keeps the exercises and the number of sets, and has no field for reps.
struct RoutineTargets: Codable, Equatable {
    private var routines: [UUID: [UUID: SetTarget]] = [:]

    static func key(for owner: UUID) -> String { "routine-targets-\(owner.atlasId).json" }

    static func load(for owner: UUID) -> RoutineTargets { (try? ProtectedFileStore.read(RoutineTargets.self, key: key(for: owner))) ?? .init() }

    static func save(_ targets: [UUID: SetTarget], of routine: UUID, for owner: UUID) {
        var all = load(for: owner)
        all.routines[routine] = targets.isEmpty ? nil : targets
        try? ProtectedFileStore.write(all, key: key(for: owner))
    }

    static func remove(for owner: UUID) { ProtectedFileStore.remove(key: key(for: owner)) }

    subscript(routine: UUID) -> [UUID: SetTarget] { routines[routine] ?? [:] }
}

extension ExerciseService {
    /// Saves a planned session as a routine. The same plan saved again replaces itself.
    @discardableResult
    func save(_ plan: RoutinePlan, for account: UUID) async throws -> WorkoutTemplate {
        let exercises = plan.items.map { item in
            ParsedExercise(name: item.name, muscleGroup: item.muscle, sets: (1...max(item.target.sets, 1)).map { ParsedSet(setNumber: $0, weightKg: nil, weightLb: nil, reps: item.target.reps, isBodyweight: false) })
        }
        let routine = try await saveTemplate(ParsedWorkout(title: plan.title, workoutType: "lift", workoutSubtype: nil, exercises: exercises), id: plan.id, userId: account)
        let stored = Dictionary(ExerciseShelf.stored(for: account).map { (ExerciseName.key($0.name), $0.id) }, uniquingKeysWith: { first, _ in first })
        let targets = plan.items.compactMap { item in stored[ExerciseName.key(item.name)].map { ($0, item.target) } }
        RoutineTargets.save(Dictionary(targets, uniquingKeysWith: { first, _ in first }), of: routine.id, for: account)
        return routine
    }
}
