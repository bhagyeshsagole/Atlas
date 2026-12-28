import Foundation

/// Where the body is before a goal, from the last weeks.
struct GoalBaseline: Equatable, Sendable {
    /// In the unit of the kind.
    let value: Double
    /// The nights, weigh-ins or sessions it rests on.
    let count: Int
    /// The usual times, for sleep. Nil when the device gives hours without times.
    var rhythm: Goal.Rhythm?
    /// How far a slider goes, and its step. It reaches past what is safe, so the person sees where Atlas stops.
    let range: ClosedRange<Double>
    let step: Double
    /// A good first target. Nil for weight, because Atlas has no opinion on what somebody should weigh.
    var suggestion: Double?
}

/// A goal before it starts: the answer, and the pentagon it would have.
struct GoalDraft: Equatable, Sendable {
    let kind: GoalPlan.Kind
    let target: Double
    let check: GoalCheck
    /// Nil when Atlas doesn't plan it.
    var goal: Goal?
    var plan: GoalPlan?
    var outline: GoalOutline?
    /// Energy a day for a weight goal. Nil until Atlas knows how much the person uses.
    var energy: StepPicture.Energy?
}

extension GoalFacts {
    /// Shares of body weight in a week. In a small study, athletes who lost 0.7% a week gained more strength than those who lost 1.4%.
    /// The other limits in this file are starting values of ours.
    private static let lossLimit = 0.007, lossUsual = 0.005, gainLimit = 0.005, gainUsual = 0.0025
    /// Added sleep in studies ran from 46 to 113 minutes.
    private static let sleepUsual = 45.0, sleepLimit = 75.0
    /// Points of VDOT in a week. We found no study that settles this.
    private static let runUsual = 1.0 / 6, runLimit = 0.25
    private static let healthyBMI = 18.5

    // MARK: - Where the body is

    func baseline(_ kind: GoalPlan.Kind) -> ViewState<GoalBaseline> {
        switch kind {
        case .sleep:
            let found = usualNights(14)
            guard found.count >= 7 else { return .insufficientData(daysCollected: found.count, required: 7) }
            let hours = kind.rounded(found.map(\.hours).reduce(0, +) / Double(found.count)), timed = found.filter { $0.asleep.duration > 0 }
            var rhythm: Goal.Rhythm?
            if timed.count >= 5, let asleep = Self.middle(timed.map { minutes($0.asleep.start) }), let wake = Self.middle(timed.map { minutes($0.asleep.end) }) {
                // People lie down about a quarter of an hour before they sleep. A bedtime after midnight belongs to the evening before.
                let bed = Int(asleep / 5) * 5 - 15
                rhythm = .init(bed: bed < 720 ? bed + 1_440 : bed, wake: Int((wake / 5).rounded()) * 5)
            }
            return .ready(GoalBaseline(value: hours, count: found.count, rhythm: rhythm, range: hours...hours + 2, step: 1.0 / 12, suggestion: kind.rounded(min(hours + 0.75, max(hours + 0.25, 8)))))
        case .weight:
            let week = (0..<7).compactMap { weights[day(today, -$0)] }, found = week.count >= 3 ? week : (0..<14).compactMap { weights[day(today, -$0)] }
            guard found.count >= 3 else { return .insufficientData(daysCollected: found.count, required: 3) }
            let kg = kind.rounded(found.reduce(0, +) / Double(found.count))
            return .ready(GoalBaseline(value: kg, count: found.count, range: kind.rounded(kg * 0.85)...kind.rounded(kg * 1.1), step: 0.1))
        case .run(let meters):
            let recent = runs.filter { $0.day >= day(today, -30) }.count, records = runs.map(\.run)
            guard recent >= 3 else { return .insufficientData(daysCollected: recent, required: 3) }
            // A typed distance says nothing about fitness. One run that a watch measured is enough.
            guard let now = RacePrediction.today(meters: meters, runs: records, now: self.now).value else { return .insufficientData(daysCollected: 0, required: 1) }
            let step = meters > 12_000 ? 60.0 : 5
            func time(_ points: Double) -> Double { (VDOT(now.vdot + points).seconds(meters: meters) / step).rounded(.up) * step }
            return .ready(GoalBaseline(value: now.seconds.rounded(), count: recent, range: min(time(6), now.seconds.rounded())...now.seconds.rounded(), step: step, suggestion: time(1.5)))
        case .lift(let exercise):
            let since = day(today, -60), found = (lifts[exercise]?.points ?? []).filter { stamp($0.date) >= since }.compactMap(\.oneRepMax).suffix(3)
            guard found.count >= 3 else { return .insufficientData(daysCollected: found.count, required: 3) }
            let kg = kind.rounded(found.reduce(0, +) / 3), step = unit == .lb ? Units.kg(pounds: 5) : 2.5
            return .ready(GoalBaseline(value: kg, count: 3, range: kg...kg * 1.25, step: step, suggestion: max(kg + step, ((kg * (1 + liftLimit * 6)) / step).rounded() * step)))
        }
    }

    /// The first year brings more. Without a year of training in the log Atlas assumes that it is the first.
    private var liftLimit: Double { firstLift.map { $0 <= day(today, -365) } == true ? 0.005 : 0.01 }

    // MARK: - The answer

    /// Checks a target and draws its plan. `usual` are the times the person typed, when no device knows them.
    func draft(_ kind: GoalPlan.Kind, target: Double, others: [Goal] = [], usual: Goal.Rhythm? = nil, id: UUID = UUID()) -> GoalDraft {
        func answer(_ check: GoalCheck) -> GoalDraft { GoalDraft(kind: kind, target: target, check: check) }
        let state = baseline(kind)
        guard let base = state.value else {
            if case .insufficientData(let found, let required) = state { return answer(.needsData(missing: required - found)) }
            return answer(.needsData(missing: 1))
        }
        let start = base.value, change = target - start
        // Less than the scale, the watch or the bar can tell apart.
        let least: Double = switch kind { case .sleep: 0.08; case .weight: 0.5; case .run: start * 0.005; case .lift: start * 0.005 }
        let isBetter = switch kind { case .sleep, .lift: change > 0; case .weight: true; case .run: change < 0 }
        guard abs(change) >= least, isBetter else { return answer(.refused(.alreadyThere)) }

        // Safety comes before everything else.
        if kind == .weight, change < 0 {
            var questions: [GoalCheck.Question] = []
            if heightCm == nil { questions.append(.height) }
            if age == nil { questions.append(.birthYear) }
            if let age, age < 18 { return answer(.refused(.under18)) }
            if let heightCm {
                let limit = (Self.healthyBMI * pow(heightCm / 100, 2) * 10).rounded(.up) / 10
                if target < limit { return answer(.refused(.underHealthyWeight(limit: limit))) }
            }
            if !questions.isEmpty { return answer(.needsAnswers(questions)) }
        }
        let rhythm = base.rhythm ?? usual
        if kind == .sleep, rhythm == nil { return answer(.needsAnswers([.usualTimes])) }

        let active = others.filter { $0.isActive && $0.id != id }
        if let same = active.first(where: { isSame($0.kind, kind) }) { return answer(.refused(.conflicts(with: same.id))) }
        guard active.count < Goal.maximum else { return answer(.refused(.tooManyGoals)) }

        let found: (check: GoalCheck, weeks: Int, shift: Int)
        switch kind {
        case .sleep: found = sleep(from: start, to: target)
        case .weight: found = weight(from: start, to: target)
        case .run(let meters): found = run(meters, from: start, to: target)
        case .lift: found = lift(from: start, to: target)
        }
        guard found.check.canStart else { return answer(found.check) }

        var goal = Goal(id: id, kind: kind, startedOn: firstDay(kind, rhythm), start: start, target: target, length: found.weeks)
        goal.rhythm = kind == .sleep ? rhythm.map { .init(bed: $0.bed, wake: $0.wake, shift: found.shift) } : nil
        if case .lift(let exercise) = kind {
            let recent = Set((lifts[exercise]?.points ?? []).map { stamp($0.date) }.filter { $0 >= day(today, -28) })
            goal.sessions = recent.count >= 10 ? 3 : 2
        }
        // Losing weight quickly and lifting or running at the peak pull against each other. One can follow the other.
        if let other = active.first(where: { clash(goal, $0) || clash($0, goal) }) { return answer(.refused(.conflicts(with: other.id))) }
        goal.leads = active.isEmpty

        var draft = answer(found.check)
        draft.goal = goal
        draft.plan = goal.plan(self)
        draft.outline = draft.plan.map { outline(of: goal, $0) }
        if kind == .weight, let expenditure, let kcal = kcal(for: goal, from: start, over: Double(goal.length) - 0.5) { draft.energy = .init(burned: Int(expenditure.kcal), target: kcal) }
        return draft
    }

    private func isSame(_ one: GoalPlan.Kind, _ other: GoalPlan.Kind) -> Bool {
        // Two distances would ask for the same three runs.
        if case .run = one, case .run = other { return true }
        return one == other
    }

    private func clash(_ one: Goal, _ other: Goal) -> Bool {
        guard one.kind == .weight, one.isLowerBetter, !other.kind.isDaily else { return false }
        return (one.start - one.target) / one.start / (Double(one.length) - 0.5) > Self.lossUsual * 1.02
    }

    /// Two or three sessions fit anywhere into seven days, so a run or a lift begins at once and a session from this morning counts.
    /// A night and a day of eating need the day itself, while there is still enough of it.
    private func firstDay(_ kind: GoalPlan.Kind, _ rhythm: Goal.Rhythm?) -> DayStamp {
        guard kind.isDaily else { return today }
        let minute = Int(minutes(now)), latest = kind == .sleep ? (rhythm?.bed ?? 1_380) - 60 : 1_080
        return minute < latest ? today : day(today, 1)
    }

    private func weeks(_ exact: Double) -> Int { max(Goal.weeks.lowerBound, Int((exact - 1e-6).rounded(.up))) }

    private func sleep(from start: Double, to target: Double) -> (GoalCheck, Int, Int) {
        let more = (target - start) * 60
        guard more <= Self.sleepLimit + 0.5 else { return (.tooFar(closer: GoalPlan.Kind.sleep.rounded(start + Self.sleepLimit / 60)), 0, 0) }
        // Part of the time in bed is spent awake, so the bedtime moves by more than the sleep that is missing.
        let shares = usualNights(14).filter { $0.asleep.duration > 0 }.map { min(1, $0.hours * 3_600 / $0.asleep.duration) }.sorted()
        let share = shares.isEmpty ? 0.9 : min(max(shares[shares.count / 2], 0.8), 1)
        let steps = Int((more / share / Double(Goal.bedtimeStep) - 0.05).rounded(.up)), length = weeks(Double(max(steps, 1)) + 2)
        return (more <= Self.sleepUsual + 0.5 ? .realistic(weeks: length) : .stretch(weeks: length, closer: GoalPlan.Kind.sleep.rounded(start + Self.sleepUsual / 60)), length, max(1, steps) * Goal.bedtimeStep)
    }

    private func weight(from start: Double, to target: Double) -> (GoalCheck, Int, Int) {
        let share = abs(target - start) / start, isLoss = target < start, longest = Double(Goal.weeks.upperBound) - 0.5
        let usual = isLoss ? Self.lossUsual : Self.gainUsual, limit = isLoss ? Self.lossLimit : Self.gainLimit
        func closer(_ rate: Double) -> Double {
            let kg = start * (1 + (isLoss ? -rate : rate) * longest)
            return isLoss ? (kg * 10).rounded(.up) / 10 : (kg * 10).rounded(.down) / 10
        }
        guard share <= limit * longest + 1e-6 else { return (.tooFar(closer: closer(limit)), 0, 0) }
        var length = min(weeks(share / usual + 0.5), Goal.weeks.upperBound), isStretch = share > usual * longest + 1e-6
        if isLoss, let expenditure {
            // Never below the person's own limit. A slower plan may still get there.
            let room = expenditure.kcal - Double(calorieFloor), needed = (start - target) * Expenditure.kcalPerKg / 7
            guard room >= 50, needed / room <= longest else { return (.refused(.belowCalorieFloor), 0, 0) }
            length = max(length, weeks(needed / room + 0.5))
            isStretch = share / (Double(length) - 0.5) > usual * 1.02
        }
        return (isStretch ? .stretch(weeks: length, closer: closer(usual)) : .realistic(weeks: length), length, 0)
    }

    private func run(_ meters: Double, from start: Double, to target: Double) -> (GoalCheck, Int, Int) {
        let now = VDOT.needed(meters: meters, seconds: start).value, gain = VDOT.needed(meters: meters, seconds: target).value - now, longest = Double(Goal.weeks.upperBound)
        // The long run comes first. It grows by a tenth in three of four weeks, and the last week is for the race.
        let need = meters <= 12_000 ? meters * 0.9 : Self.longRun(for: meters), growing = log(max(1, need / max(longestRun, 1_000))) / log(1.1)
        let ready = Int(growing.rounded(.up)) + Int(growing / 3) + 1
        guard ready <= Goal.weeks.upperBound else {
            let long = longestRun * pow(1.1, 11), distance = long / 0.9 <= 12_000 ? long / 0.9 : long / 0.85
            return (.refused(.distanceTooLong(closer: (distance / 500).rounded(.down) * 500)), 0, 0)
        }
        func closer(_ rate: Double) -> Double { (VDOT(now + rate * longest).seconds(meters: meters) / 5).rounded(.up) * 5 }
        guard gain <= Self.runLimit * longest + 0.01 else { return (.tooFar(closer: closer(Self.runLimit)), 0, 0) }
        let length = max(min(weeks(gain / Self.runUsual), Goal.weeks.upperBound), ready)
        return (gain > Self.runUsual * longest + 0.01 ? .stretch(weeks: length, closer: closer(Self.runUsual)) : .realistic(weeks: length), length, 0)
    }

    private func lift(from start: Double, to target: Double) -> (GoalCheck, Int, Int) {
        let share = (target - start) / start, usual = liftLimit * 0.6, longest = Double(Goal.weeks.upperBound) - 0.5
        func closer(_ rate: Double) -> Double { (start * (1 + rate * longest) * 2).rounded(.down) / 2 }
        guard share <= liftLimit * longest + 1e-6 else { return (.tooFar(closer: closer(liftLimit)), 0, 0) }
        let length = min(weeks(share / usual + 0.5), Goal.weeks.upperBound)
        return (share > usual * longest + 1e-6 ? .stretch(weeks: length, closer: closer(usual)) : .realistic(weeks: length), length, 0)
    }

    // MARK: - Food for a weight goal

    /// Energy for one day that reaches the target in the weeks that are left. Nil until Atlas knows how much the person uses.
    func kcal(for goal: Goal, from kg: Double, over weeks: Double) -> Int? {
        guard let expenditure, weeks > 0 else { return nil }
        let limit = kg * (goal.isLowerBetter ? Self.lossLimit : Self.gainLimit), wanted = (goal.target - kg) / weeks
        let kcal = expenditure.kcal + min(max(wanted, -limit), limit) * Expenditure.kcalPerKg / 7
        return max(goal.isLowerBetter ? calorieFloor : 0, Int((kcal / 10).rounded()) * 10)
    }

    /// The food target for the week that runs now, at most 150 kcal from the one before. Nil when it stays.
    func newFoodTarget(for goal: Goal, _ plan: GoalPlan) -> Int? {
        guard goal.kind == .weight, plan.state == .active, let week = plan.current, !goal.fedWeeks.contains(week.number) else { return nil }
        let left = Double(plan.weeks.count - week.number) + 0.5
        guard let wanted = kcal(for: goal, from: plan.now ?? goal.start, over: left) else { return nil }
        guard let old = target?.kcal else { return wanted }
        let next = min(max(wanted, old - 150), old + 150)
        return abs(next - old) >= 30 ? next : nil
    }

    /// Protein for someone without a target of their own. A review of 49 studies saw no more muscle above about 1.6 g for each kilogram.
    static func protein(for kg: Double) -> Int { Int((kg * 1.6 / 5).rounded()) * 5 }
}
