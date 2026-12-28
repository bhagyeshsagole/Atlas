import Foundation

/// What to do next time, from what the athlete did. Double progression: more reps first, then more weight.
struct Progression: Equatable, Sendable {
    struct Goal: Codable, Equatable, Sendable {
        var reps = 6...10
        var rir = 2.0
        /// The smallest step the athlete can load, in kilograms.
        var step = 2.5
    }

    enum Action: Equatable, Sendable {
        case addWeight, addReps, hold, reduce, deload
    }

    enum Reason: Equatable, Sendable {
        case reachedTop, easierThanPlanned, stillInRange, missedTwice, missedOnce, lowRecovery, plateau
    }

    let action: Action
    let reason: Reason
    let kg: Double
    let reps: ClosedRange<Int>

    /// `sessions` are newest first, with the working sets of one exercise. Nil without a usable session.
    static func next(after sessions: [[StrengthSet]], goal: Goal = Goal(), recovery: RecoveryScore.Band? = nil,
                     plateau: Bool = false) -> Progression? {
        let history = sessions.map { $0.filter { $0.kind.countsForStrength && $0.kg > 0 && $0.reps > 0 } }.filter { !$0.isEmpty }
        guard let last = history.first, let top = last.map(\.kg).max(), goal.step > 0 else { return nil }
        let atTop = last.filter { $0.kg == top }
        func round(_ kg: Double) -> Double { max(goal.step, (kg / goal.step).rounded() * goal.step) }
        func plan(_ action: Action, _ reason: Reason, _ kg: Double, _ reps: ClosedRange<Int>? = nil) -> Progression {
            Progression(action: action, reason: reason, kg: kg, reps: reps ?? goal.reps)
        }
        if plateau { return plan(.deload, .plateau, round(top * 0.9)) }

        let worst = atTop.map(\.reps).min() ?? 0
        let spare = atTop.compactMap(\.rir)
        let averageSpare = spare.isEmpty ? nil : spare.reduce(0, +) / Double(spare.count)
        if worst < goal.reps.lowerBound {
            let before = history.dropFirst().first.map { $0.filter { $0.kg == top }.map(\.reps).min() ?? goal.reps.lowerBound }
            let twice = before.map { $0 < goal.reps.lowerBound } ?? false
            return twice ? plan(.reduce, .missedTwice, min(top, round(top * 0.95) < top ? round(top * 0.95) : top - goal.step)) : plan(.hold, .missedOnce, top)
        }
        // A tired day changes the plan for that day only. The next session starts from the same history.
        if recovery == .easy || recovery == .rest { return plan(.hold, .lowRecovery, top) }
        if worst >= goal.reps.upperBound, averageSpare.map({ $0 >= goal.rir - 1 }) ?? true { return plan(.addWeight, .reachedTop, top + goal.step) }
        if let averageSpare, averageSpare >= goal.rir + 2 { return plan(.addWeight, .easierThanPlanned, top + goal.step) }
        return plan(.addReps, .stillInRange, top, min(worst + 1, goal.reps.upperBound)...goal.reps.upperBound)
    }
}

/// No progress for weeks, together with a sign that the athlete is tired.
struct Plateau: Equatable, Sendable {
    static let sessions = 5
    static let days = 21

    let since: Date
    let bestKg: Double
    /// With low recovery or soreness as well. Without them, changing reps or exercise comes before a lighter week.
    let suggestsDeload: Bool

    static func find(_ points: [StrengthPoint], tiredDays: Int, soreDays: Int, calendar: Calendar = .current) -> Plateau? {
        let ordered = points.compactMap { point in point.oneRepMax.map { (date: point.date, kg: $0) } }.sorted { $0.date < $1.date }
        guard ordered.count >= sessions, let last = ordered.last,
              let cutoff = calendar.date(byAdding: .day, value: -days, to: last.date),
              let best = ordered.filter({ $0.date <= cutoff }).max(by: { $0.kg < $1.kg }) else { return nil }
        let recent = ordered.filter { $0.date > cutoff }
        // One percent is less than a normal day's difference.
        guard recent.count >= 3, let now = recent.map(\.kg).max(), now <= best.kg * 1.01 else { return nil }
        return Plateau(since: best.date, bestKg: best.kg, suggestsDeload: tiredDays >= 3 || soreDays >= 3)
    }
}

/// One session of one exercise on a chart.
struct StrengthPoint: Equatable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let topKg: Double
    let topReps: Int
    /// Nil when the session had no set that supports an estimate.
    let oneRepMax: Double?
    let volume: Double
    let confidence: Confidence
}

/// Everything derived from sets. It is always worked out from the sets themselves, so editing or deleting an old workout
/// corrects every later number.
struct StrengthLog: Equatable, Sendable {
    enum RecordKind: String, Codable, CaseIterable, Sendable { case weight, reps, volume, oneRepMax }

    struct Record: Equatable, Sendable {
        let kind: RecordKind
        let exercise: UUID
        let workout: UUID
        let date: Date
        let value: Double
        /// What it beat. Nil for the first session, which sets a mark and beats nothing.
        let previous: Double?
        /// For the most reps at one weight.
        var kg: Double?
    }

    /// Exercises that the person calls one lift share their points and records.
    private(set) var points: PerLift<[StrengthPoint]>
    private(set) var records: PerLift<[Record]>
    let formula: OneRepMax
    let bodyweight: Double?

    init(_ sets: [StrengthSet], lifts: SameLifts = SameLifts(), formula: OneRepMax = .epley, bodyweight: Double? = nil) {
        (points, records) = (PerLift(lifts), PerLift(lifts))
        self.formula = formula
        self.bodyweight = bodyweight
        for (exercise, sets) in Dictionary(grouping: sets, by: { lifts.lead(of: $0.exercise) }) { build(exercise, sets) }
    }

    /// Works out the exercises that changed and keeps the others. The result equals a full rebuild.
    mutating func update(_ exercises: Set<UUID>, with sets: [StrengthSet]) {
        let lifts = points.lifts
        for exercise in Set(exercises.map(lifts.lead)) {
            points[exercise] = nil
            records[exercise] = nil
            build(exercise, sets.filter { lifts.lead(of: $0.exercise) == exercise })
        }
    }

    private mutating func build(_ exercise: UUID, _ all: [StrengthSet]) {
        let working = all.filter { $0.kind.isWorking && $0.reps > 0 }
        guard !working.isEmpty else { return }
        var points: [StrengthPoint] = [], found: [Record] = [], best: [RecordKind: Double] = [:], repsAt: [Double: Int] = [:]
        let workouts = Dictionary(grouping: working, by: \.workout).sorted {
            ($0.value.map(\.date).min()!, $0.key.uuidString) < ($1.value.map(\.date).min()!, $1.key.uuidString)
        }
        for (workout, sets) in workouts {
            let date = sets.map(\.date).min()!
            let isFirst = points.isEmpty
            let straight = sets.filter(\.kind.countsForStrength)
            let volume = sets.map(\.volume).reduce(0, +)
            let estimate = straight.compactMap { formula.estimate($0, bodyweight: bodyweight) }.max { $0.kg < $1.kg }
            let top = sets.max { ($0.kg, $0.reps) < ($1.kg, $1.reps) }!
            func note(_ kind: RecordKind, _ value: Double, kg: Double? = nil) {
                guard value > (best[kind] ?? 0) else { return }
                if !isFirst { found.append(Record(kind: kind, exercise: exercise, workout: workout, date: date, value: value, previous: best[kind], kg: kg)) }
                best[kind] = value
            }
            if let heaviest = straight.map(\.kg).max() { note(.weight, heaviest) }
            note(.volume, volume)
            // A guess from a long set shouldn't be announced as a record.
            if let estimate, estimate.confidence > .low { note(.oneRepMax, estimate.kg) }
            for (kg, group) in Dictionary(grouping: straight, by: \.kg).sorted(by: { $0.key < $1.key }) where kg > 0 {
                let reps = group.map(\.reps).max()!
                if let previous = repsAt[kg], reps > previous {
                    found.append(Record(kind: .reps, exercise: exercise, workout: workout, date: date, value: Double(reps), previous: Double(previous), kg: kg))
                }
                repsAt[kg] = max(repsAt[kg] ?? 0, reps)
            }
            points.append(StrengthPoint(id: workout, date: date, topKg: top.kg, topReps: top.reps, oneRepMax: estimate?.kg,
                                        volume: volume, confidence: estimate?.confidence ?? .low))
        }
        self.points[exercise] = points
        if !found.isEmpty { records[exercise] = found }
    }
}
