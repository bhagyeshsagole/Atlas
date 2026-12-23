import Foundation
import Observation

/// Lifting: the next weight, plates, records, muscles and gyms.
@MainActor @Observable
final class StrengthStore {
    /// What the logger shows before the first set of an exercise.
    struct Plan: Equatable, Sendable {
        let exercise: UUID
        /// The working sets of the last session with this exercise.
        let last: [StrengthSet]
        /// Nil without a usable session.
        let next: Progression?
        let plateau: Plateau?
        let goal: ExerciseGoal?
        let records: [StrengthLog.Record]
        /// The note for this exercise in the current gym, such as a seat height.
        let setup: String?
    }

    var formula: OneRepMax { didSet { context.set(formula, "formula"); recalculate() } }
    /// Used for exercises with body weight and for relative strength. Nil until the athlete gives one.
    var bodyweightKg: Double? { didSet { context.set(bodyweightKg, "bodyweight"); recalculate() } }
    var unit: MassUnit { didSet { context.set(unit, "massUnit") } }
    var gymID: UUID? { didSet { context.set(gymID, "gym") } }

    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore
    private let journal: JournalStore

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore, journal: JournalStore) {
        self.context = context
        self.history = history
        self.recovery = recovery
        self.journal = journal
        formula = context.setting("formula", .epley)
        bodyweightKg = context.setting("bodyweight", nil)
        unit = context.setting("massUnit", .lb)
        gymID = context.setting("gym", nil)
    }

    private func recalculate() { Task { await history.load(force: true) } }

    // MARK: - Gyms

    var gyms: [GymProfile] { context.records.list(.gym) }
    /// A full gym in the athlete's unit until they add their own.
    var gym: GymProfile { gyms.first { $0.id == gymID } ?? gyms.first ?? .preset(.commercial, name: "Gym", unit: unit) }

    func save(_ gym: GymProfile) {
        context.records.save(gym, .gym)
        if gymID == nil { gymID = gym.id }
    }

    func remove(_ gym: GymProfile) {
        context.records.remove(gym.id, .gym)
        if gymID == gym.id { gymID = gyms.first?.id }
    }

    /// Keeps a note for one exercise in the current gym.
    func setup(_ note: String?, for exercise: UUID) {
        var gym = gym
        gym.setup[exercise] = note.flatMap { $0.isEmpty ? nil : $0 }
        save(gym)
    }

    // MARK: - Before and during a set

    func plan(for exercise: UUID) -> Plan {
        let sets = history.current.sets.filter { $0.exercise == exercise && $0.kind.isWorking }
        let sessions = Dictionary(grouping: sets, by: \.workout).values.sorted { ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast) }
        let goal = context.records.find(exercise, .progression)
        let plateau = plateau(exercise)
        return Plan(exercise: exercise, last: sessions.first ?? [],
                    next: Progression.next(after: sessions, goal: goal?.goal ?? .init(), recovery: recovery.score.value?.band, plateau: plateau?.suggestsDeload ?? false),
                    plateau: plateau, goal: goal, records: history.current.log.records[exercise] ?? [], setup: gym.setup[exercise])
    }

    func save(_ goal: ExerciseGoal) { context.records.save(goal, .progression) }

    /// What the bar needs. Nil when the target is lighter than the bar or the rack can't make it.
    func plates(for kg: Double, on loaded: [Double] = []) -> PlateLoad? {
        PlateLoad.solve(unit.from(kg: kg), in: unit, bar: gym.bar, rack: gym.rack, current: loaded)
    }

    func warmup(for kg: Double) -> WarmupRamp? { WarmupRamp.build(for: unit.from(kg: kg), in: unit, bar: gym.bar, rack: gym.rack) }

    /// Exercises for the same movement that this gym has. The ones the athlete knows come first.
    func swaps(for exercise: UUID) -> [SwapCandidate] {
        let all = history.current.exercises.values.map { SwapCandidate(id: $0.id, name: $0.name, movement: $0.movement) }
        guard let current = all.first(where: { $0.id == exercise }) else { return [] }
        let known = Dictionary(grouping: history.current.sets, by: \.exercise).mapValues { Set($0.map(\.workout)).count }
        return Swaps.options(for: current, in: all, gym: gym, known: known)
    }

    /// A workout card to print or send, with a box for each set and the weight of the next step.
    func printSheet(_ name: String, exercises: [(id: UUID, sets: Int)]) -> PrintSheet {
        let rows = exercises.compactMap { item -> PrintSheet.Row? in
            guard let exercise = history.current.exercises[item.id] else { return nil }
            let plan = plan(for: item.id)
            let target = plan.next.map { next in
                let weight = next.kg > 0 ? (unit.from(kg: next.kg) * 2).rounded(.toNearestOrAwayFromZero) / 2 : nil
                return [weight.map { "\($0.formatted()) \(unit.rawValue)" }, next.reps.count == 1 ? "\(next.reps.lowerBound) reps" : "\(next.reps.lowerBound) to \(next.reps.upperBound) reps", plan.setup].compactMap(\.self).joined(separator: ", ")
            }
            return .init(text: exercise.name, detail: target ?? plan.setup, boxes: max(1, min(item.sets, 12)))
        }
        return PrintSheet(title: name, subtitle: gym.name, sections: [.init(title: "Exercises", rows: rows)])
    }

    /// Reads "3x8 at 185" or "225 for 5 rpe 8". It gives a draft that the athlete confirms.
    func read(_ text: String) -> SetPhrase? { SetPhrase(text, defaultUnit: unit) }

    /// Records in a session that isn't saved yet, against everything before it.
    func records(in sets: [StrengthSet]) -> [StrengthLog.Record] {
        let ids = Set(sets.map(\.id)), workouts = Set(sets.map(\.workout)), exercises = Set(sets.map(\.exercise))
        var log = history.current.log
        log.update(exercises, with: history.current.sets.filter { !ids.contains($0.id) && !workouts.contains($0.workout) } + sets)
        return exercises.flatMap { log.records[$0] ?? [] }.filter { workouts.contains($0.workout) }
    }

    // MARK: - Looking back

    var muscles: ViewState<[MuscleWeek]> {
        history.state.then { history in
            let weeks = MuscleWeek.all(history.sets, movements: history.movements, now: context.now(), calendar: context.calendar)
            return weeks.isEmpty ? .empty : .estimated(weeks, Estimate(confidence: .medium, method: "Sets of the last seven days. Rest is a straight line over 72 hours"))
        }
    }

    func chart(_ exercise: UUID, _ range: ChartRange) -> ChartSeries {
        ChartSeries((history.current.log.points[exercise] ?? []).compactMap { point in point.oneRepMax.map { (point.date, $0) } },
                    range: range, end: context.now(), calendar: context.calendar)
    }

    private func plateau(_ exercise: UUID) -> Plateau? {
        let since = context.daysAgo(14)
        let tired = recovery.score.value.map { $0.band == .easy || $0.band == .rest ? 1 : 0 } ?? 0
        let sore = (journal.state.value ?? []).filter { $0.day >= since && $0.tag == .soreness }.count
        return Plateau.find(history.current.log.points[exercise] ?? [], tiredDays: tired, soreDays: sore, calendar: context.calendar)
    }

    /// The best estimate of each big lift in the last 12 weeks, with the total. A lift without a session is missing and never zero.
    struct Total: Equatable, Sendable {
        let squat: Double?, bench: Double?, deadlift: Double?
        var kg: Double? { squat.flatMap { s in bench.flatMap { b in deadlift.map { s + b + $0 } } } }
    }

    var total: Total {
        let since = context.daysAgo(84), history = history.current
        func best(_ lift: BigLift) -> Double? {
            history.exercises.values.filter { BigLift(name: $0.name) == lift }
                .flatMap { history.log.points[$0.id] ?? [] }.filter { $0.date >= since }.compactMap(\.oneRepMax).max()
        }
        return Total(squat: best(.squat), bench: best(.bench), deadlift: best(.deadlift))
    }

    /// Nil without all three lifts and a body weight.
    func dots(female: Bool) -> Double? { total.kg.flatMap { kg in bodyweightKg.flatMap { RelativeStrength.dots(totalKg: kg, bodyweightKg: $0, female: female) } } }
    func wilks(female: Bool) -> Double? { total.kg.flatMap { kg in bodyweightKg.flatMap { RelativeStrength.wilks(totalKg: kg, bodyweightKg: $0, female: female) } } }
}
