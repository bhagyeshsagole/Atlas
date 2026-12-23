import Foundation

/// A timed workout such as max hangs, repeaters, density hangs or a circuit.
struct IntervalPlan: Codable, Equatable, Sendable {
    var name: String
    var work: Int
    var rest: Int
    var reps: Int
    var sets: Int
    var setRest: Int
    /// Time to chalk up and get into position before the first hang.
    var prepare = 15
    /// Seconds before each hang when the timer warns. Zero turns it off.
    var warning = 10
    /// The last seconds that are counted out loud or by touch.
    var countdown = 3

    static let maxHangs = IntervalPlan(name: "Max hangs", work: 10, rest: 180, reps: 5, sets: 1, setRest: 0)
    static let repeaters = IntervalPlan(name: "Repeaters 7/3", work: 7, rest: 3, reps: 6, sets: 6, setRest: 180)
    static let density = IntervalPlan(name: "Density hangs", work: 20, rest: 20, reps: 4, sets: 3, setRest: 180)
    static let everyMinute = IntervalPlan(name: "Every minute", work: 20, rest: 40, reps: 10, sets: 1, setRest: 0)

    struct Phase: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case prepare, work, rest, setRest }
        let kind: Kind
        var seconds: Int
        /// From 1.
        let rep: Int
        let set: Int
    }

    var phases: [Phase] {
        guard work > 0, reps > 0, sets > 0 else { return [] }
        var all = prepare > 0 ? [Phase(kind: .prepare, seconds: prepare, rep: 1, set: 1)] : []
        for set in 1...sets {
            for rep in 1...reps {
                all.append(Phase(kind: .work, seconds: work, rep: rep, set: set))
                if rep < reps, rest > 0 { all.append(Phase(kind: .rest, seconds: rest, rep: rep + 1, set: set)) }
            }
            if set < sets, setRest > 0 { all.append(Phase(kind: .setRest, seconds: setRest, rep: 1, set: set + 1)) }
        }
        return all
    }
}

/// A running interval timer. It stores when it started and how long it was paused, and works out the rest from the clock.
/// Suspension, a locked phone or a late redraw can't make it drift.
struct IntervalClock: Codable, Equatable, Sendable {
    let plan: IntervalPlan
    private(set) var phases: [IntervalPlan.Phase]
    private(set) var startedAt: Date
    private(set) var pausedAt: Date?

    init(_ plan: IntervalPlan, startedAt: Date) {
        self.plan = plan
        phases = plan.phases
        self.startedAt = startedAt
    }

    struct Moment: Equatable, Sendable {
        let phase: IntervalPlan.Phase
        let index: Int
        /// Whole seconds left, where the last second shows 1.
        let remaining: Int
        let endsAt: Date
        let isPaused: Bool
    }

    /// Nil when the workout is over.
    func moment(at now: Date) -> Moment? {
        let clock = pausedAt ?? now
        var end = startedAt
        for (index, phase) in phases.enumerated() {
            end = end.addingTimeInterval(TimeInterval(phase.seconds))
            if clock < end {
                let shift = pausedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
                return Moment(phase: phase, index: index, remaining: max(1, Int(end.timeIntervalSince(clock).rounded(.up))),
                              endsAt: end.addingTimeInterval(shift), isPaused: pausedAt != nil)
            }
        }
        return nil
    }

    func isFinished(at now: Date) -> Bool { moment(at: now) == nil }

    /// Seconds of work that were completed.
    func worked(at now: Date) -> Int {
        let current = moment(at: now)
        let done = phases.prefix(current?.index ?? phases.count).filter { $0.kind == .work }.map(\.seconds).reduce(0, +)
        guard let current, current.phase.kind == .work else { return done }
        return done + current.phase.seconds - current.remaining
    }

    mutating func pause(at now: Date) { if pausedAt == nil, !isFinished(at: now) { pausedAt = now } }

    mutating func resume(at now: Date) {
        guard let paused = pausedAt else { return }
        startedAt = startedAt.addingTimeInterval(max(0, now.timeIntervalSince(paused)))
        pausedAt = nil
    }

    /// Makes the current phase longer or shorter. Removing more than is left moves on to the next phase.
    mutating func adjust(by seconds: Int, at now: Date) {
        guard let current = moment(at: now) else { return }
        phases[current.index].seconds += max(seconds, -current.remaining)
    }

    mutating func skip(at now: Date) { moment(at: now).map { adjust(by: -$0.remaining, at: now) } }

    enum Cue: Equatable, Sendable { case warning, count(Int), start, stop, finished }

    /// Everything the athlete should hear or feel from now on. Schedule these before the app is suspended.
    func cues(after now: Date) -> [(date: Date, cue: Cue)] {
        guard pausedAt == nil else { return [] }
        var all: [(date: Date, cue: Cue)] = [], start = startedAt
        for (index, phase) in phases.enumerated() {
            let end = start.addingTimeInterval(TimeInterval(phase.seconds))
            if phase.kind == .work {
                all.append((start, .start))
            } else if phases.indices.contains(index + 1) {
                if plan.warning > plan.countdown, phase.seconds > plan.warning { all.append((end.addingTimeInterval(-TimeInterval(plan.warning)), .warning)) }
                for second in stride(from: min(plan.countdown, phase.seconds - 1), to: 0, by: -1) { all.append((end.addingTimeInterval(-TimeInterval(second)), .count(second))) }
            }
            if phase.kind == .work { all.append((end, index == phases.count - 1 ? .finished : .stop)) }
            start = end
        }
        return all.filter { $0.date > now }
    }
}

enum GripKind: String, Codable, CaseIterable, Sendable { case halfCrimp, openHand, threeFingerDrag, fullCrimp, pinch, sloper }

/// One set of hangs as it was done.
struct HangSet: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date: Date
    var grip: GripKind
    /// Millimeters.
    var edge: Int
    /// Added weight. Negative when a pulley takes some away.
    var addedKg: Double
    var seconds: Int
    var reps: Int

    /// The load as a share of body weight, where 1.2 is 120%. Nil without a body weight.
    func share(bodyweight: Double?) -> Double? { bodyweight.flatMap { $0 > 0 ? ($0 + addedKg) / $0 : nil } }
}

/// Counts a session with one tap and times the rest on the ground.
struct BurnCounter: Codable, Equatable, Sendable {
    private(set) var burns: [Burn] = []
    struct Burn: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        let date: Date
        let outcome: ClimbOutcome
        var project: UUID?
    }

    mutating func log(_ outcome: ClimbOutcome, project: UUID? = nil, at now: Date) { burns.append(Burn(date: now, outcome: outcome, project: project)) }
    mutating func undo() { _ = burns.popLast() }

    /// Seconds since the last try. Nil before the first.
    func rest(at now: Date) -> Int? { burns.last.map { max(0, Int(now.timeIntervalSince($0.date))) } }

    /// Longer after a failed try. A common guide, not a measurement.
    var suggestedRest: Int? { burns.last.map { $0.outcome == .attempt ? 240 : 120 } }
    func isRested(at now: Date) -> Bool { rest(at: now).map { $0 >= (suggestedRest ?? 0) } ?? true }
}

/// How the hands feel, from 1 (fine) to 5.
struct HandCheck: Codable, Equatable, Sendable {
    var date: Date
    var skin: Int?
    var fingers: Int?
    var forearms: Int?
    /// The finger or pulley that hurts.
    var place: String?
    var conditions: String?

    enum Advice: String, Sendable {
        case fine
        case easierGrips
        /// No hangboard and no crimps until it has settled. Training advice, not a diagnosis.
        case restFingers
    }

    /// A high value now, or a rise of two points over the last week, asks for rest.
    static func advice(_ checks: [HandCheck], now: Date) -> Advice? {
        let recent = checks.filter { $0.date <= now && now.timeIntervalSince($0.date) <= 7 * 86_400 }.sorted { $0.date < $1.date }
        guard let last = recent.last else { return nil }
        let fingers = last.fingers ?? 0
        let before = recent.dropLast().compactMap(\.fingers).min()
        if fingers >= 4 || (fingers >= 3 && before.map { fingers - $0 >= 2 } ?? false) { return .restFingers }
        return fingers == 3 || (last.skin ?? 0) >= 4 || (last.forearms ?? 0) >= 4 ? .easierGrips : .fine
    }
}
