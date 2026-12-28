import Foundation

/// The one thing to do today, with real numbers for its picture.
extension GoalFacts {
    func step(of goal: Goal, stage: Int, in week: GoalWeek) -> GoalStep? {
        switch goal.kind {
        case .sleep: sleepStep(goal, stage)
        case .weight: foodStep(goal, week)
        case .run, .lift: trainingStep(goal, stage, week).map { step in
            guard step.reason.isRest || step.isDone, let first = week.startsOn else { return step }
            var step = step
            step.next = sessionDays(of: goal, from: first).first { !$0.isDone && ($0.day.map { $0 > today } ?? false) }?.day.map(date)
            return step
        }
        }
    }

    /// The main step of a week that hasn't begun.
    func preview(of goal: Goal, stage: Int) -> StepPicture? {
        guard stage <= goal.length else { return nil }
        return switch goal.kind {
        case .sleep: night(goal, stage)
        case .weight: nil
        case .run(let meters): run(goal, meters, stage, session: 0).picture
        case .lift(let exercise): lift(goal, exercise, stage, session: 0).picture
        }
    }

    private func make(_ goal: Goal, on day: DayStamp, _ reason: GoalStep.Reason, _ picture: StepPicture, time: Date? = nil, canTickOff: Bool = true, isDone: Bool = false) -> GoalStep {
        GoalStep(id: "\(goal.id.uuidString.lowercased())-\(day.text)", goal: goal.id, day: date(day), reason: reason, time: time, picture: picture, canTickOff: canTickOff, isDone: isDone)
    }

    // MARK: - Sleep

    private func night(_ goal: Goal, _ stage: Int) -> StepPicture? {
        guard let rhythm = goal.rhythm, let bed = goal.bed(stage) else { return nil }
        func clock(_ minutes: Int) -> Int { (minutes % 1_440 + 1_440) % 1_440 }
        return .night(.init(lightsLow: clock(bed - Goal.windDown), bed: clock(bed), wake: clock(rhythm.wake), usualBed: clock(rhythm.bed), usualWake: clock(rhythm.wake)))
    }

    /// Minutes after the midnight before an evening, by the clock, so a change to summer time doesn't move a bedtime.
    func time(_ minutes: Int, on evening: DayStamp) -> Date {
        let day = date(day(evening, minutes / 1_440))
        return calendar.date(bySettingHour: minutes % 1_440 / 60, minute: minutes % 60, second: 0, of: day) ?? day
    }

    private func sleepStep(_ goal: Goal, _ stage: Int) -> GoalStep? {
        guard let picture = night(goal, stage), let bed = goal.bed(stage) else { return nil }
        // Before four in the morning the evening isn't over.
        let before = day(today, -1), isLate = calendar.component(.hour, from: now) < AthleteDay.rollover
        let evening = isLate && before >= goal.startedOn && !isOff(before, for: goal) && nights[before] == nil ? before : today
        let isHolding = stage > 1 && goal.shift(stage) == goal.shift(stage - 1)
        return make(goal, on: evening, isHolding ? .keepWakeTime : .earlierThanUsual(minutes: goal.shift(stage)), picture, time: time(bed, on: evening), isDone: goal.ticks.contains(evening))
    }

    // MARK: - Weight

    private func foodStep(_ goal: Goal, _ week: GoalWeek) -> GoalStep {
        let first = week.startsOn ?? today, index = max(0, min(6, days(from: first, to: today))), isDone = week.slots.indices.contains(index) && week.slots[index] == .done
        let weighed = (0..<7).filter { weights[day(first, $0)] != nil }.count
        var step: GoalStep
        if tracksFood, let expenditure, let target = targets.on(today, current: target)?.target {
            let burned = Int(expenditure.kcal)
            step = make(goal, on: today, .energyGap(kcal: burned - target.kcal), .energyGap(.init(burned: burned, target: target.kcal, eaten: food[today].map { Int($0.kcal) })), canTickOff: false, isDone: isDone)
        } else {
            step = make(goal, on: today, .weighIn, .weighIns((0..<7).reversed().map { weights[day(today, -$0)] }), canTickOff: false, isDone: isDone)
        }
        step.asksForWeight = weights[today] == nil && weighed < 4
        return step
    }

    // MARK: - Training

    /// Sessions spread over the week. A day without one is part of the plan.
    private func trainingStep(_ goal: Goal, _ stage: Int, _ week: GoalWeek) -> GoalStep? {
        guard let first = week.startsOn else { return nil }
        let isDone = isTrained(today, for: goal), before = week.done - (isDone ? 1 : 0)
        let open = (0..<7).map { day(first, $0) }.filter { !isOff($0, for: goal) }
        let index = open.filter { $0 < today }.count, left = open.count - index
        let due = (goal.sessions == 3 ? [0, 2, 4] : [0, 3]).filter { $0 <= index }.count
        func session(_ number: Int) -> (reason: GoalStep.Reason, picture: StepPicture) {
            switch goal.kind {
            case .run(let meters): run(goal, meters, stage, session: number)
            case .lift(let exercise): lift(goal, exercise, stage, session: number)
            default: (.rest, .sets([]))
            }
        }
        let rest: StepPicture = if case .run = goal.kind { .intervals([]) } else { .sets([]) }
        if isDone {
            let done = session(min(before, goal.sessions - 1))
            return make(goal, on: today, done.reason, done.picture, isDone: true)
        }
        guard before < goal.sessions, due > before, band != .rest else { return make(goal, on: today, .rest, rest, canTickOff: false) }
        let next = session(before)
        // The muscle had its work today with something else. Doing the lift on top is a choice, so it can still be ticked off.
        if case .lift(let exercise) = goal.kind, let lift = lifts[exercise], let muscle = lift.muscle, lift.muscleDays.contains(today), left > 1 {
            return make(goal, on: today, .muscleRest(muscle), next.picture)
        }
        // Two demanding days in a row are only for a week that has no other room.
        if next.reason != .easySession, isTrained(day(today, -1), for: goal), left > goal.needed - before { return make(goal, on: today, .rest, rest, canTickOff: false) }
        return make(goal, on: today, next.reason, next.picture)
    }

    // MARK: - Running

    /// The longest run of the last 30 days. Runs over 110% of it went with more injuries.
    var longestRun: Double {
        let since = day(today, -30), before = runs.filter { $0.day < today }
        // After a break the old distance is no measure any more.
        return before.filter { $0.day >= since }.map(\.run.meters).max() ?? (before.map(\.run.meters).max() ?? 4_000) * 0.7
    }

    /// The long run that a distance asks for.
    static func longRun(for meters: Double) -> Double { meters <= 12_000 ? max(6_000, meters * 1.3) : meters <= 25_000 ? meters * 0.85 : 30_000 }

    /// `ahead` counts the weeks until then. The runs grow with them, and the fitness is the one the plan expects.
    func run(_ goal: Goal, _ meters: Double, _ stage: Int, session: Int, ahead: Int = 0) -> (reason: GoalStep.Reason, picture: StepPicture) {
        let now = latest(goal) ?? goal.start, fitness = VDOT.needed(meters: meters, seconds: ahead > 0 ? min(now, goal.expected(stage - 1)) : now)
        // Three of four weeks add a tenth to the long run.
        let limit = longestRun * pow(1.1, 1 + Double(ahead) * 0.75)
        func middle(_ effort: VDOT.Effort) -> Double { let pace = fitness.pace(effort); return (pace.lowerBound + pace.upperBound) / 2 }
        func part(_ effort: StepPicture.Segment.Effort, _ meters: Double, _ pace: Double) -> StepPicture.Segment {
            .init(effort: effort, seconds: Int((pace * meters / 1_000).rounded()), meters: meters, pace: pace.rounded())
        }
        func round(_ meters: Double, to step: Double) -> Double { (meters / step).rounded(.down) * step }
        let easy = middle(.easy)
        let recent = runs.filter { $0.day >= day(today, -28) && $0.day < today }.map(\.run.meters), usual = recent.isEmpty ? 4_000 : recent.reduce(0, +) / Double(recent.count)
        let short = round(min(max(usual, 3_000), max(limit, 3_000)), to: 500)
        let position = (stage - 1) % 4, isMark = goal.isMark(stage)

        if session == 1 { return (.easySession, .intervals([part(.easy, short, easy)])) }
        if session >= 2 {
            // The week with a mark is lighter, so its test shows what is there.
            let long = min(limit, Self.longRun(for: meters)) * (isMark ? 0.7 : 1)
            return (.longSession, .intervals([part(.easy, max(round(long, to: 500), short), easy)]))
        }

        let warm = 1_600.0, cool = 1_000.0
        if isMark {
            let distance = max(1_500, round(min(meters, stage >= goal.length ? 10_000 : 5_000, max(limit - warm, 1_500)), to: 100))
            let pace = VDOT.needed(meters: meters, seconds: goal.expected(stage)).seconds(meters: distance) / distance * 1_000
            return (.test, .intervals([part(.easy, warm, easy), part(.hard, distance, pace), part(.easy, cool, easy)]))
        }
        // Up to five kilometers the breath is the limit, and above that the pace that can be held for an hour.
        let isShort = meters <= 5_000, pace = middle(isShort ? .interval : .threshold)
        let length = round(((isShort ? 240 : 480) / pace * 1_000), to: 200), week = recent.reduce(0, +) / 4
        // Starting values of ours: 8% of the week in fast parts and 10% in steady ones, and never fewer than a session needs to work.
        let share = Int(week * (isShort ? 0.08 : 0.1) / length), wanted = (isShort ? [4, 5, 5] : [2, 3, 3])[min(position, 2)]
        let room = Int((limit - warm - cool) / length), count = max(2, min(wanted, max(share, isShort ? 3 : 2), max(room, 2)))
        let pause = Int(((length / 1_000 * pace) * (isShort ? 0.5 : 0.15) / 15).rounded()) * 15
        let repeats = (0..<count).flatMap { index -> [StepPicture.Segment] in
            [part(isShort ? .hard : .steady, length, pace)] + (index < count - 1 ? [.init(effort: .rest, seconds: pause)] : [])
        }
        return (.hardSession, .intervals([part(.easy, warm, easy)] + repeats + [part(.easy, cool, easy)]))
    }

    // MARK: - Lifting

    func lift(_ goal: Goal, _ exercise: UUID, _ stage: Int, session: Int, ahead: Int = 0) -> (reason: GoalStep.Reason, picture: StepPicture) {
        let lift = lifts[exercise] ?? Lift(), now = latest(goal) ?? goal.start, best = ahead > 0 ? max(now, goal.expected(stage - 1)) : now, position = (stage - 1) % 4, isMark = goal.isMark(stage)
        // Heavier with fewer repetitions over three weeks, then a week that shows what is there. The second session is lighter.
        let plan: (share: Double, sets: Int, reps: Int) = session == 0 ? (isMark ? (0.88, 3, 3) : [(0.75, 4, 6), (0.79, 4, 5), (0.83, 4, 4)][min(position, 2)]) : isMark ? (0.65, 2, 6) : (0.68, 3, 8)
        let tired = lift.needsDeload || band == .easy ? 0.9 : 1
        let step = unit == .lb ? Units.kg(pounds: 5) : 2.5
        func load(_ kg: Double) -> Double { max(step, (kg / step).rounded() * step) }
        let weight = load(best * plan.share * tired)
        let warm: [StepPicture.SetBlock] = if lift.isBarbell, let ramp = WarmupRamp.build(for: unit.from(kg: weight), in: unit, bar: gym.bar, rack: gym.rack) {
            ramp.steps.map { .init(kg: gym.rack.unit.kg($0.weight), reps: $0.reps, isWarmup: true) }
        } else {
            [(0.5, 8), (0.75, 4)].map { StepPicture.SetBlock(kg: load(weight * $0.0), reps: $0.1, isWarmup: true) }.filter { $0.kg < weight }
        }
        return (isMark && session == 0 ? .test : .workingWeight, .sets(warm + Array(repeating: .init(kg: weight, reps: plan.reps), count: plan.sets)))
    }
}
