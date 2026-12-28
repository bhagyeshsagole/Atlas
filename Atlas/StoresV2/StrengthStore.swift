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
        let sets = history.current.sets(of: exercise).filter(\.kind.isWorking)
        let sessions = Dictionary(grouping: sets, by: \.workout).values.sorted { ($0.first?.date ?? .distantPast) > ($1.first?.date ?? .distantPast) }
        let goal = goal(for: exercise)
        let plateau = plateau(exercise)
        return Plan(exercise: exercise, last: sessions.first ?? [],
                    next: Progression.next(after: sessions, goal: goal?.goal ?? .init(), recovery: recovery.score.value?.band, plateau: plateau?.suggestsDeload ?? false),
                    plateau: plateau, goal: goal, records: history.current.log.records[exercise] ?? [], setup: setup(for: exercise))
    }

    /// The newest edit counts, because an older version can have left a second one. A goal of another name of the same lift counts too.
    private func goal(for exercise: UUID) -> ExerciseGoal? {
        let goals = context.records.list(.progression), names = history.current.lifts.all(exercise)
        return (goals.first { $0.value.id == exercise } ?? goals.first { names.contains($0.value.id) })?.value
    }

    private func setup(for exercise: UUID) -> String? {
        let notes = gym.setup
        return notes[exercise] ?? history.current.lifts.all(exercise).sorted { $0.uuidString < $1.uuidString }.lazy.compactMap { notes[$0] }.first
    }

    func save(_ goal: ExerciseGoal) { context.records.save(OwnGoal(goal, of: context.account), .progression, happenedAt: context.now()) }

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
        // Another name for the same lift is no swap.
        let names = history.current.lifts.all(exercise).subtracting([exercise])
        return Swaps.options(for: current, in: all.filter { !names.contains($0.id) }, gym: gym, known: known)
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

    // MARK: - One lift, one history

    /// Pairs of names that look like one lift, the most used first. Ask about one at a time.
    var matches: [LiftMatch] { history.current.matches }

    /// Every exercise that counts as this lift, the most used name first. Only itself when nothing was put together.
    func names(of exercise: UUID) -> [Tables.ExerciseRow] {
        let log = history.current, lead = log.lifts.lead(of: exercise)
        return log.lifts.all(exercise).compactMap { log.exercises[$0] }.sorted { ($0.id == lead ? 0 : 1, $0.name, $0.id.uuidString) < ($1.id == lead ? 0 : 1, $1.name, $1.id.uuidString) }
    }

    /// Puts two lifts together. No set changes, so `separate` brings both histories back.
    func merge(_ one: UUID, with other: UUID) async {
        guard !history.current.lifts.isSame(one, other) else { return }
        let left = history.current.lifts.all(one), right = history.current.lifts.all(other)
        // An earlier no between other names of the two would hold them apart.
        for link in context.records.list(.exerciseLink) where !link.isSame && link.pair != [one, other] && !link.pair.isDisjoint(with: left) && !link.pair.isDisjoint(with: right) {
            context.records.remove(link.id, .exerciseLink)
        }
        link(one, other, isSame: true)
        await history.settingsChanged()
    }

    /// The answer no to a match. It isn't offered again.
    func keepApart(_ one: UUID, _ other: UUID) async {
        link(one, other, isSame: false)
        await history.settingsChanged()
    }

    /// Takes one exercise out of its lift, also when Atlas put them together because the names are equal. The others stay together.
    func separate(_ exercise: UUID) async {
        let others = history.current.lifts.all(exercise).subtracting([exercise]).sorted { $0.uuidString < $1.uuidString }
        guard !others.isEmpty else { return }
        for other in others { link(exercise, other, isSame: false) }
        // They may have been connected only through this one.
        for (one, other) in zip(others, others.dropFirst()) { link(one, other, isSame: true) }
        await history.settingsChanged()
    }

    /// The same two exercises give the same document on every phone of one person, in either order.
    private func link(_ one: UUID, _ other: UUID, isSame: Bool) {
        let pair = [one, other].sorted { $0.uuidString < $1.uuidString }
        let id = EnduranceStore.linked(EnduranceStore.linked(pair[0], pair[1].uuidString), context.account.uuidString)
        context.records.save(ExerciseLink(id: id, first: pair[0], second: pair[1], isSame: isSame), .exerciseLink, happenedAt: context.now())
    }

    // MARK: - Looking back

    var muscles: ViewState<[MuscleWeek]> {
        history.state.then { history in
            let weeks = MuscleWeek.all(history.sets, movements: history.movements, now: context.now(), calendar: context.calendar)
            return weeks.isEmpty ? .empty : .estimated(weeks, Estimate(confidence: .medium, method: "Sets of the last seven days. Rest is a straight line over 72 hours"))
        }
    }

    /// How strong each muscle is against its own starting mark, from the last sixteen weeks. It never says that a muscle grew.
    var marks: ViewState<[MuscleMark]> {
        history.state.then { log in
            // How rested a muscle is changes within hours, and the rest only with the log.
            let key = MarksKey(revision: history.revision, hour: Int(context.now().timeIntervalSince1970 / 3_600))
            if lastMarks?.key != key {
                lastMarks = (key, MuscleMark.all(log.log, sets: log.sets, movements: log.movements, names: log.exercises.mapValues(\.name), now: context.now(), calendar: context.calendar))
            }
            guard let marks = lastMarks?.marks, !marks.isEmpty else { return .empty }
            return .ready(marks)
        }
    }

    private struct MarksKey: Equatable { let revision: Int, hour: Int }
    @ObservationIgnored private var lastMarks: (key: MarksKey, marks: [MuscleMark])?

    /// The best estimate of a big lift in the last twelve weeks, from sets of ten reps or fewer, and how many sessions had one.
    func recentBest(_ lift: BigLift) -> (kg: Double?, sessions: Int) {
        let since = context.daysAgo(84), history = history.current
        let names = Set(history.exercises.values.filter { BigLift(name: $0.name) == lift }.map { history.lifts.lead(of: $0.id) })
        let points = names.flatMap { history.log.points[$0] ?? [] }.filter { $0.date >= since && $0.confidence > .low && $0.oneRepMax != nil }
        return (points.compactMap(\.oneRepMax).max(), Set(points.map(\.id)).count)
    }

    // MARK: - Tape

    /// Measurements that the person took with a tape, oldest first. They stand for themselves, and no mark is worked out from them.
    var tape: [TapeMeasure] { context.records.list(.tape).sorted { ($0.day, $0.place.rawValue) < ($1.day, $1.place.rawValue) } }

    /// One for each place and day. A second one on the same day replaces the first.
    func measure(_ place: TapeMeasure.Place, cm: Double, on day: Date? = nil) {
        guard (5...300).contains(cm) else { return }
        let stamp = context.day(day ?? context.now())
        let measure = TapeMeasure(id: EnduranceStore.linked(context.account, "tape-\(place.rawValue)-\(stamp.text)"), day: stamp, place: place, cm: cm)
        context.records.save(measure, .tape, happenedAt: day ?? context.now())
    }

    func remove(_ measure: TapeMeasure) { context.records.remove(measure.id, .tape) }

    func chart(_ exercise: UUID, _ range: ChartRange) -> ChartSeries {
        ChartSeries((history.current.log.points[exercise] ?? []).compactMap { point in point.oneRepMax.map { (point.date, $0) } },
                    range: range, end: context.now(), calendar: context.calendar)
    }

    func plateau(_ exercise: UUID) -> Plateau? {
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
