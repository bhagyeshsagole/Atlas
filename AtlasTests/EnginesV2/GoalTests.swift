import Foundation
import Testing
@testable import Atlas

/// Somebody who lives through a goal day by day. Facts are built the way the store builds them, and weeks close the same way.
private struct Life {
    var nights: [Night] = [], weighings: [Weighing] = [], intake: [IntakeDay] = [], runs: [RunRecord] = [], points: [StrengthPoint] = []
    var modes: [AthleteMode] = [], targets: [FoodTarget] = []
    var expenditure: Double?
    let bench = UUID(uuidString: "00000000-0000-4000-8000-00000000be0c")!
    let first = at(2026, 9, 7)

    func facts(_ now: Date) -> GoalFacts {
        var facts = GoalFacts(now: now, calendar: chicago, nights: nights.filter { $0.day <= now }, weighings: weighings.filter { $0.day <= now }, intake: intake.filter { $0.day <= now },
                              runs: runs.filter { $0.date <= now }, modes: modes)
        facts.lifts[bench] = .init(points: points.filter { $0.date <= now })
        facts.targets = targets
        facts.target = targets.last
        facts.expenditure = expenditure.map { Expenditure(kcal: $0, low: $0 - 150, high: $0 + 150, completeDays: 20, partialDays: [], weeklyChangeKg: 0) }
        (facts.heightCm, facts.age) = (180, 25)
        return facts
    }

    mutating func sleep(on evening: Date, bed: Int, hours: Double, wake: Int = 420) {
        let start = evening.addingTimeInterval(Double(bed) * 60), day = evening.days(1)
        nights.append(Night(day: day, asleep: DateInterval(start: start, end: max(day.addingTimeInterval(Double(wake) * 60), start.addingTimeInterval(hours * 3_600))), hours: hours))
    }

    mutating func press(on day: Date, kg: Double, reps: Int, best: Double) {
        points.append(StrengthPoint(id: UUID(), date: day.addingTimeInterval(18 * 3_600), topKg: kg, topReps: reps, oneRepMax: best, volume: kg * Double(reps), confidence: .high))
    }

    /// Two weeks of 6 h 45 with the light out at ten to midnight.
    static var tired: Life {
        var life = Life()
        for back in 1...14 { life.sleep(on: life.first.days(-back), bed: 1_430 + (back.isMultiple(of: 2) ? 10 : -10), hours: 6.75) }
        return life
    }
}

/// Runs a goal for some days. `live` adds what happened on a day, with the step that Atlas showed at noon.
private func simulate(_ goal: Goal, _ life: inout Life, days: Int, closing: Bool = true, _ live: (inout Life, inout Goal, Int, GoalPlan) -> Void) -> (goal: Goal, plans: [GoalPlan]) {
    var goal = goal, plans: [GoalPlan] = []
    for index in 0..<days {
        let noon = life.first.days(index).addingTimeInterval(13 * 3_600), facts = life.facts(noon), plan = goal.plan(facts)
        plans.append(plan)
        if closing, let closed = goal.closing(plan, facts) { goal = closed }
        if goal.end != nil { break }
        live(&life, &goal, index, plan)
    }
    return (goal, plans)
}

private func start(_ life: Life, _ kind: GoalPlan.Kind, _ target: Double, others: [Goal] = []) -> GoalDraft { life.facts(life.first.addingTimeInterval(9 * 3_600)).draft(kind, target: target, others: others) }

@Suite struct GoalPlanTests {
    // MARK: - Sleep

    @Test func `Eight weeks of sleep on plan reach both marks and the goal`() throws {
        var life = Life.tired
        let draft = start(life, .sleep, 8), goal = try #require(draft.goal)
        #expect(draft.check == .stretch(weeks: 8, closer: 7.5))
        #expect(goal.start == 6.75 && goal.rhythm == .init(bed: 1_415, wake: 420, shift: 90))
        #expect(draft.plan?.weeks.count == 8 && (draft.plan?.weeks ?? []).filter { $0.mark != nil }.map(\.number) == [4, 8])

        var bedtimes: [Int] = []
        let (done, plans) = simulate(goal, &life, days: 70) { life, goal, index, plan in
            guard case .night(let night) = plan.todayStep?.picture else { return }
            bedtimes.append(night.bed)
            #expect(night.wake == 420 && night.lightsLow == night.bed - 45)
            // Two late evenings in every week.
            let isLate = index % 7 >= 5, bed = isLate ? 1_440 : night.bed + 15
            life.sleep(on: life.first.days(index), bed: bed, hours: Double(1_440 + 420 - bed) / 60 * 0.98)
        }
        #expect(bedtimes.first == 1_400 && bedtimes[7] == 1_385 && bedtimes.last == 1_325)
        let last = try #require(plans.last)
        #expect(last.weeks.allSatisfy { $0.result == .reached } && done.end != nil)
        #expect(last.weeks[3].mark?.isReached == true)
        #expect(plans.dropLast().allSatisfy { !$0.weeks.isEmpty })
    }

    @Test func `A missed week repeats its bedtime, adds a layer and moves the mark`() throws {
        var life = Life.tired
        let goal = try #require(start(life, .sleep, 8).goal)
        let (_, plans) = simulate(goal, &life, days: 24) { life, _, index, plan in
            guard case .night(let night) = plan.todayStep?.picture else { return }
            let isLate = index / 7 == 1 ? index % 7 < 3 : false
            life.sleep(on: life.first.days(index), bed: isLate ? 1_440 : night.bed + 10, hours: isLate ? 6 : 7.2)
        }
        // On the third late evening five of seven can't be reached any more.
        #expect(plans[10].current?.isLost == true && plans[9].current?.isLost == false)
        let after = plans[15]
        #expect(after.weeks.count == 9 && after.weeks[1].result == .missed && after.current?.number == 3 && after.current?.isRepeat == true)
        #expect(after.weeks.filter { $0.mark != nil }.map(\.number) == [5, 9])
        guard case .night(let before) = plans[8].todayStep?.picture, case .night(let again) = plans[15].todayStep?.picture else { Issue.record("No night"); return }
        #expect(before.bed == again.bed)
        // The first good evening after the missed week is known the next noon.
        #expect(plans[15].isComeback && !plans[16].isComeback && !plans[4].isComeback)
        #expect(after.weeks.map(\.number) == Array(1...9))
    }

    @Test func `Ticks alone fill the layers and never reach a mark`() throws {
        var life = Life.tired
        let goal = try #require(start(life, .sleep, 7.5).goal)
        let (done, plans) = simulate(goal, &life, days: 90) { life, goal, index, _ in goal.ticks.insert(DayStamp(life.first.days(index), calendar: chicago)) }
        let last = try #require(plans.last)
        #expect(last.weeks.allSatisfy { $0.done == 7 && $0.mark?.isReached != true && $0.measured == nil })
        // The plan waits two more weeks for the body and then ends without claiming anything.
        #expect(last.weeks.count == goal.length + Goal.extraWeeks && done.end != nil && last.now == nil)
        #expect(last.news(on: DayStamp(noon, calendar: chicago), calendar: chicago).map(\.kind) == [.finished(isReached: false)])
    }

    @Test func `A measured night has the last word over a tick`() throws {
        var life = Life.tired
        var goal = try #require(start(life, .sleep, 8).goal)
        goal.ticks = [DayStamp(life.first, calendar: chicago)]
        let evening = life.facts(life.first.addingTimeInterval(22 * 3_600))
        #expect(goal.plan(evening).weeks[0].slots[0] == .done && goal.plan(evening).todayStep?.isDone == true)
        life.sleep(on: life.first, bed: 1_500, hours: 5.8)
        #expect(goal.plan(life.facts(life.first.days(1).addingTimeInterval(9 * 3_600))).weeks[0].slots[0] == .missed)
    }

    @Test func `Before four in the morning the step is still last evening's`() throws {
        let life = Life.tired, goal = try #require(start(life, .sleep, 8).goal)
        let late = goal.plan(life.facts(life.first.days(1).addingTimeInterval(1_800)))
        #expect(late.todayStep?.day == life.first)
        #expect(late.todayStep?.time == life.first.addingTimeInterval(1_400 * 60))
        // A night that hasn't arrived is open until noon.
        #expect(goal.plan(life.facts(life.first.days(1).addingTimeInterval(8 * 3_600))).weeks[0].slots[0] == .ahead)
        #expect(goal.plan(life.facts(life.first.days(1).addingTimeInterval(13 * 3_600))).weeks[0].slots[0] == .missed)
    }

    @Test func `A bedtime after midnight stays on its evening`() throws {
        var life = Life()
        for back in 1...14 { life.sleep(on: life.first.days(-back), bed: 1_500, hours: 6.5, wake: 480) }
        let goal = try #require(start(life, .sleep, 7).goal)
        #expect(goal.rhythm?.bed == 1_485)
        let step = try #require(goal.plan(life.facts(life.first.addingTimeInterval(20 * 3_600))).todayStep)
        #expect(step.time == life.first.days(1).addingTimeInterval(30 * 60) && step.day == life.first)
        guard case .night(let night) = step.picture else { Issue.record("No night"); return }
        #expect(night.bed == 30 && night.usualBed == 45 && night.lightsLow == 1_425)
    }

    // MARK: - Breaks

    @Test func `Being ill pauses the week and adds one layer at most`() throws {
        var life = Life.tired
        life.modes = [AthleteMode(id: UUID(), kind: .sick, start: life.first.days(9), end: life.first.days(30))]
        let goal = try #require(start(life, .sleep, 8).goal)
        let (_, plans) = simulate(goal, &life, days: 40) { life, _, index, plan in
            life.sleep(on: life.first.days(index), bed: 1_380, hours: 7.4)
        }
        #expect(plans[12].state == .paused(since: life.first.days(9)) && plans[12].todayStep == nil)
        #expect(plans[25].state == .paused(since: life.first.days(9)) && plans[25].weeks.count == 9)
        let back = plans[32]
        #expect(back.state == .active && back.weeks[1].result == .paused && back.current?.number == 3 && back.weeks.count == 9)
        #expect(back.current?.startsOn == DayStamp(life.first.days(31), calendar: chicago) && back.current?.isRepeat == false)
    }

    @Test func `An injury pauses training and leaves sleep alone`() throws {
        var life = Life.tired
        life.modes = [AthleteMode(id: UUID(), kind: .injury(.quads), start: life.first, end: nil)]
        let goal = try #require(start(life, .sleep, 7.5).goal)
        #expect(goal.plan(life.facts(life.first.addingTimeInterval(9 * 3_600))).state == .active)
        let run = Goal(id: UUID(), kind: .run(meters: 5_000), startedOn: goal.startedOn, start: 1_600, target: 1_550, length: 6)
        #expect(run.plan(life.facts(life.first.addingTimeInterval(9 * 3_600))).state == .paused(since: life.first))
    }

    @Test func `A goal nobody uses pauses itself after two weeks and can go on`() throws {
        var life = Life.tired
        var goal = try #require(start(life, .sleep, 8).goal)
        life.nights = []
        let months = goal.plan(life.facts(life.first.days(120)))
        #expect(months.state == .paused(since: life.first.days(14)) && months.weeks.count == 10 && months.todayStep == nil)
        #expect(months.news(on: DayStamp(life.first.days(120), calendar: chicago), calendar: chicago).map(\.kind) == [.unused(since: life.first.days(14))])
        goal.resumed = [DayStamp(life.first.days(120), calendar: chicago)]
        let again = goal.plan(life.facts(life.first.days(120).addingTimeInterval(9 * 3_600)))
        #expect(again.state == .active && again.current?.number == 3 && again.current?.isRepeat == true && again.weeks.count == 10)
    }

    @Test func `A break the person asked for asks for nothing`() throws {
        var life = Life.tired
        var goal = try #require(start(life, .sleep, 8).goal)
        for index in 0..<4 { life.sleep(on: life.first.days(index), bed: 1_390, hours: 7.3) }
        goal.pauses = [.init(from: DayStamp(life.first.days(4), calendar: chicago))]
        let plan = goal.plan(life.facts(life.first.days(5).addingTimeInterval(13 * 3_600)))
        #expect(plan.state == .paused(since: life.first.days(4)) && plan.weeks[0].slots == [.done, .done, .done, .done, .paused, .paused, .paused] && plan.weeks[0].needed == 3)
        #expect(plan.news(on: DayStamp(life.first.days(5), calendar: chicago), calendar: chicago).isEmpty)
        goal.pauses[0].to = DayStamp(life.first.days(5), calendar: chicago)
        let back = goal.plan(life.facts(life.first.days(6).addingTimeInterval(13 * 3_600)))
        #expect(back.state == .active && back.weeks[0].slots.last == .ahead && back.weeks[0].needed == 4)
    }

    @Test func `Weeks that closed stay when the phone loses its nights`() throws {
        var life = Life.tired
        let goal = try #require(start(life, .sleep, 8).goal)
        func live(_ life: inout Life, _ goal: inout Goal, _ index: Int, _ plan: GoalPlan) {
            guard case .night(let night) = plan.todayStep?.picture else { return }
            life.sleep(on: life.first.days(index), bed: index % 5 == 0 ? 1_440 : night.bed + 10, hours: 7.1)
        }
        var same = life
        let closed = simulate(goal, &life, days: 40, live), open = simulate(goal, &same, days: 40, closing: false, live)
        #expect(closed.plans == open.plans)
        #expect(closed.goal.closed.count == 4)
        var empty = life
        empty.nights = life.nights.filter { $0.day >= life.first.days(34) }
        #expect(closed.goal.plan(empty.facts(life.first.days(39).addingTimeInterval(13 * 3_600))).weeks.prefix(4) == closed.plans.last!.weeks.prefix(4))
        let data = try JSONEncoder().encode(closed.goal)
        #expect(try JSONDecoder().decode(Goal.self, from: data) == closed.goal)
    }

    // MARK: - Weight

    @Test func `Twelve weeks of losing weight follow the scale and never one weighing`() throws {
        var life = Life()
        for back in 0..<7 { life.weighings.append(Weighing(day: life.first.days(-back), kg: 82.4)) }
        life.expenditure = 2_700
        let draft = start(life, .weight, 77.6), goal = try #require(draft.goal)
        #expect(draft.check == .realistic(weeks: 13) && draft.energy?.burned == 2_700)
        let energy = try #require(draft.energy?.target)
        #expect((2_250...2_300).contains(energy))
        life.targets = [FoodTarget(id: UUID(), since: goal.startedOn, kcal: energy, proteinG: 130)]
        var kg = 82.4, fed: Set<Int> = [1], shifts: [Int] = []
        let (done, plans) = simulate(goal, &life, days: 110) { life, goal, index, plan in
            // The body uses less than Atlas believed at first.
            life.expenditure = index < 21 ? 2_700 : 2_560
            goal.fedWeeks = Array(fed)
            if let next = life.facts(life.first.days(index).addingTimeInterval(13 * 3_600)).newFoodTarget(for: goal, plan), let week = plan.current {
                fed.insert(week.number)
                shifts.append(next - life.targets.last!.kcal)
                life.targets.append(FoodTarget(id: UUID(), since: DayStamp(life.first.days(index), calendar: chicago), kcal: next, proteinG: 130))
            }
            let eaten = Double(life.targets.last!.kcal)
            life.intake.append(IntakeDay(day: life.first.days(index), kcal: eaten))
            kg -= (2_560 - eaten) / 7_700
            life.weighings.append(Weighing(day: life.first.days(index), kg: kg + (index.isMultiple(of: 2) ? 0.9 : -0.9)))
        }
        #expect(shifts.allSatisfy { abs($0) <= 150 } && !shifts.isEmpty)
        #expect(done.end != nil && plans.last?.weeks.last?.mark?.isReached == true)
        // One light morning on the way ended nothing.
        #expect(life.weighings.first { $0.kg <= 77.6 }!.day < life.first.days(plans.count - 4))
        #expect((10...16).contains(plans.last!.weeks.count))
        #expect(plans[30].todayStep?.reason == .energyGap(kcal: 2_560 - life.targets.last { $0.since <= DayStamp(life.first.days(30), calendar: chicago) }!.kcal))
    }

    @Test func `Eating far too little or half a log isn't a good day`() throws {
        var life = Life()
        for back in 0..<7 { life.weighings.append(Weighing(day: life.first.days(-back), kg: 82)) }
        life.expenditure = 2_700
        let goal = try #require(start(life, .weight, 79).goal)
        life.targets = [FoodTarget(id: UUID(), since: goal.startedOn, kcal: 2_200, proteinG: 130)]
        for (index, kcal) in [2_150, 900, 2_600, 1_800].enumerated() { life.intake.append(IntakeDay(day: life.first.days(index), kcal: Double(kcal))) }
        life.intake.append(IntakeDay(day: life.first.days(4), kcal: 2_100, isComplete: false))
        let plan = goal.plan(life.facts(life.first.days(5).addingTimeInterval(13 * 3_600)))
        #expect(plan.weeks[0].slots == [.done, .missed, .missed, .done, .missed, .ahead, .ahead])
    }

    @Test func `Without a known need Atlas asks for weigh-ins and invents no number`() throws {
        var life = Life()
        for back in 0..<3 { life.weighings.append(Weighing(day: life.first.days(-back * 2), kg: 82)) }
        let draft = start(life, .weight, 79)
        #expect(draft.check.canStart && draft.energy == nil)
        let step = try #require(draft.plan?.todayStep)
        #expect(step.reason == .weighIn && step.picture == .weighIns([nil, nil, 82, nil, 82, nil, 82]) && !step.canTickOff)
    }

    // MARK: - Training

    private func runner(_ life: inout Life, weekly: [Double] = [5_000, 6_000, 8_000]) {
        for week in 1...5 {
            for (index, meters) in weekly.enumerated() {
                life.runs.append(RunRecord(id: UUID(), date: life.first.days(-7 * week + index * 2).addingTimeInterval(7 * 3_600), meters: meters, seconds: meters / 1_000 * 370, source: .watch))
            }
        }
        life.runs.append(RunRecord(id: UUID(), date: life.first.days(-3).addingTimeInterval(9 * 3_600), meters: 5_000, seconds: 1_620, source: .race))
    }

    @Test func `A run goal has a hard, an easy and a long day, and no run is over a tenth longer than the longest`() throws {
        var life = Life()
        runner(&life)
        let draft = start(life, .run(meters: 5_000), 1_530), goal = try #require(draft.goal)
        #expect(draft.check.canStart && goal.start == 1_620 && goal.sessions == 3)
        var reasons: [GoalStep.Reason] = [], longest = 8_000.0
        let (done, plans) = simulate(goal, &life, days: 7 * 16) { life, goal, index, plan in
            guard let step = plan.todayStep, step.reason != .rest, case .intervals(let parts) = step.picture else { return }
            reasons.append(step.reason)
            let meters = parts.compactMap(\.meters).reduce(0, +)
            let recent = life.facts(life.first.days(index).addingTimeInterval(13 * 3_600)).longestRun
            #expect(meters <= recent * 1.1 + 1, "\(step.reason) \(meters) after \(recent)")
            longest = max(longest, meters)
            // A test is run a little faster than the plan expects.
            let test = parts.first { $0.effort == .hard }
            if step.reason == .test, let test { life.runs.append(RunRecord(id: UUID(), date: life.first.days(index).addingTimeInterval(17 * 3_600), meters: test.meters!, seconds: Double(test.seconds) * 0.995, source: .watch)) }
            life.runs.append(RunRecord(id: UUID(), date: life.first.days(index).addingTimeInterval(18 * 3_600), meters: meters, seconds: Double(parts.map(\.seconds).reduce(0, +)), source: .watch))
        }
        #expect(Array(reasons.prefix(3)) == [.hardSession, .easySession, .longSession] && reasons.contains(.test))
        #expect(done.end != nil && plans.last?.weeks.last?.mark?.isReached == true && plans.last!.weeks.contains { $0.number == 4 && $0.mark?.isReached == true })
        #expect(plans.allSatisfy { $0.weeks.allSatisfy { $0.slots.count == 3 && $0.needed == 2 } })
        #expect(longest <= 8_800)
    }

    @Test func `Easy runs say nothing about a mark`() throws {
        var life = Life()
        runner(&life)
        let goal = try #require(start(life, .run(meters: 5_000), 1_560).goal)
        let (_, plans) = simulate(goal, &life, days: 7 * 5) { life, _, index, _ in
            if index % 2 == 0 { life.runs.append(RunRecord(id: UUID(), date: life.first.days(index).addingTimeInterval(18 * 3_600), meters: 6_000, seconds: 6 * 380, source: .watch)) }
        }
        let week = try #require(plans.last?.weeks[3])
        #expect(week.result == .reached && week.mark != nil && week.mark?.measured == nil)
    }

    @Test func `A lift reaches its marks with three sessions, and a real weight on the bar ends it`() throws {
        var life = Life()
        for back in 1...9 { life.press(on: life.first.days(-3 * back), kg: 80, reps: 5, best: 92.5) }
        let draft = start(life, .lift(exercise: life.bench), 100), goal = try #require(draft.goal)
        #expect(draft.check.canStart && goal.start == 92.5 && goal.sessions == 2)
        var best = 92.5, tests = 0
        let (done, plans) = simulate(goal, &life, days: 7 * 17) { life, _, index, plan in
            guard let step = plan.todayStep, step.reason != .rest, case .sets(let sets) = step.picture, let work = sets.last else { return }
            #expect(sets.contains(where: \.isWarmup) && sets.filter { !$0.isWarmup }.allSatisfy { $0.kg <= best && $0.kg.truncatingRemainder(dividingBy: 2.5) == 0 })
            best += 0.5
            if step.reason == .test { tests += 1 }
            life.press(on: life.first.days(index), kg: work.kg, reps: work.reps, best: best)
        }
        #expect(done.end != nil && tests >= 1 && plans.last?.weeks.last?.mark?.isReached == true)
        #expect(plans.last!.weeks.count <= goal.length)

        var strong = Life()
        for back in 1...9 { strong.press(on: strong.first.days(-3 * back), kg: 80, reps: 5, best: 92.5) }
        strong.press(on: strong.first, kg: 100, reps: 1, best: 100)
        let same = Goal(id: UUID(), kind: .lift(exercise: strong.bench), startedOn: goal.startedOn, start: 92.5, target: 100, length: 10)
        #expect(same.plan(strong.facts(strong.first.addingTimeInterval(20 * 3_600))).state == .finished(strong.first))
    }

    @Test func `Rest days, a tired body and a full week ask for nothing`() throws {
        var life = Life()
        runner(&life)
        let goal = try #require(start(life, .run(meters: 5_000), 1_560).goal)
        life.runs.append(RunRecord(id: UUID(), date: life.first.addingTimeInterval(8 * 3_600), meters: 6_000, seconds: 2_000, source: .watch))
        let today = goal.plan(life.facts(life.first.addingTimeInterval(13 * 3_600)))
        #expect(today.todayStep?.isDone == true && today.todayStep?.reason == .hardSession)
        #expect(goal.plan(life.facts(life.first.days(1).addingTimeInterval(13 * 3_600))).todayStep?.reason == .rest)
        var tired = life.facts(life.first.days(2).addingTimeInterval(13 * 3_600))
        #expect(goal.plan(tired).todayStep?.reason == .easySession)
        tired.band = .rest
        #expect(goal.plan(tired).todayStep?.reason == .rest)
    }
}

@Suite struct GoalCheckTests {
    private func weigher(_ kg: Double, height: Double? = 180, age: Int? = 25, burns: Double? = 2_700) -> GoalFacts {
        let first = at(2026, 9, 7)
        var facts = GoalFacts(now: first.addingTimeInterval(9 * 3_600), calendar: chicago, weighings: (0..<7).map { Weighing(day: first.days(-$0), kg: kg) })
        facts.expenditure = burns.map { Expenditure(kcal: $0, low: $0, high: $0, completeDays: 20, partialDays: [], weeklyChangeKg: 0) }
        (facts.heightCm, facts.age) = (height, age)
        return facts
    }

    @Test func `Unsafe weight goals are refused with their reason`() {
        // 18.5 times 1.8 squared is 59.94.
        #expect(weigher(64).draft(.weight, target: 59).check == .refused(.underHealthyWeight(limit: 60)))
        #expect(weigher(80, age: 17).draft(.weight, target: 78).check == .refused(.under18))
        #expect(weigher(80, height: nil, age: nil).draft(.weight, target: 78).check == .needsAnswers([.height, .birthYear]))
        #expect(weigher(80, burns: 1_630).draft(.weight, target: 76).check == .refused(.belowCalorieFloor))
        // Gaining weight needs neither, and a young lifter may do it.
        #expect(weigher(64, height: nil, age: 16).draft(.weight, target: 66).check.canStart)
        #expect(weigher(80).draft(.weight, target: 80.2).check == .refused(.alreadyThere))
        #expect(GoalFacts(now: noon, calendar: chicago).draft(.weight, target: 70).check == .needsData(missing: 3))
    }

    @Test func `A target too far away comes with the closest safe one`() {
        let facts = weigher(100)
        guard case .tooFar(let closer) = facts.draft(.weight, target: 80).check else { Issue.record("Not too far"); return }
        // 0.7% a week for fifteen and a half weeks.
        #expect(near(closer, 89.2, 0.05) && facts.draft(.weight, target: closer).check.canStart)
        guard case .stretch(16, let easier) = facts.draft(.weight, target: 90).check else { Issue.record("No stretch"); return }
        #expect(facts.draft(.weight, target: easier).check == .realistic(weeks: 16))
        // The slider gives more weeks for more kilograms.
        let weeks = stride(from: 98.0, through: 93, by: -1).compactMap { facts.draft(.weight, target: $0).plan?.weeks.count }
        #expect(weeks == weeks.sorted() && Set(weeks).count > 3)
    }

    @Test func `A person who uses little energy gets a slower plan and never one under their limit`() throws {
        let facts = weigher(60, height: 160, burns: 1_800), draft = facts.draft(.weight, target: 58)
        #expect(draft.check.canStart && (draft.energy?.target ?? 0) >= 1_600)
        let slow = try #require(draft.goal?.length), fast = try #require(weigher(60, height: 160, burns: 2_600).draft(.weight, target: 58).goal?.length)
        #expect(slow > fast)
        // Three kilograms would take 17 weeks at 200 kcal a day.
        #expect(facts.draft(.weight, target: 57).check == .refused(.belowCalorieFloor))
    }

    @Test func `Sleep needs a week of nights and asks for at most 75 minutes more`() {
        var life = Life()
        for back in 1...5 { life.sleep(on: life.first.days(-back), bed: 1_430, hours: 6.5) }
        #expect(start(life, .sleep, 7).check == .needsData(missing: 2))
        for back in 6...10 { life.sleep(on: life.first.days(-back), bed: 1_430, hours: 6.5) }
        #expect(start(life, .sleep, 8.5).check == .tooFar(closer: 7.75))
        #expect(start(life, .sleep, 7.75).check == .stretch(weeks: 8, closer: 7.25))
        guard case .realistic(let weeks) = start(life, .sleep, 7).check else { Issue.record("Not realistic"); return }
        #expect((4...6).contains(weeks))
        #expect(start(life, .sleep, 6.5).check == .refused(.alreadyThere))
    }

    @Test func `Hours without times ask for the usual times`() {
        var life = Life()
        life.nights = (1...10).map { Night(day: life.first.days(-$0), asleep: DateInterval(start: life.first.days(-$0), duration: 0), hours: 6.5) }
        #expect(start(life, .sleep, 7).check == .needsAnswers([.usualTimes]))
        let draft = life.facts(life.first.addingTimeInterval(9 * 3_600)).draft(.sleep, target: 7, usual: .init(bed: 1_410, wake: 415))
        #expect(draft.check.canStart && draft.goal?.rhythm?.bed == 1_410)
    }

    @Test func `A marathon after short runs is too long, and fitness grows only so fast`() {
        var facts = Life(), first = facts.first
        for back in 1...12 { facts.runs.append(RunRecord(id: UUID(), date: first.days(-back * 2).addingTimeInterval(7 * 3_600), meters: 5_000, seconds: 1_620, source: .watch)) }
        guard case .refused(.distanceTooLong(let closer)) = start(facts, .run(meters: 42_195), 15_000).check else { Issue.record("Not too long"); return }
        #expect((10_000...21_097).contains(closer))
        guard case .tooFar(let time) = start(facts, .run(meters: 5_000), 1_200).check else { Issue.record("Not too far"); return }
        #expect(start(facts, .run(meters: 5_000), time).check.canStart && time > 1_300)
        #expect(start(facts, .run(meters: 5_000), 1_700).check == .refused(.alreadyThere))
        first = facts.first
        facts.runs = facts.runs.map { RunRecord(id: $0.id, date: $0.date, meters: $0.meters, seconds: $0.seconds, source: .manual) }
        #expect(start(facts, .run(meters: 5_000), 1_500).check == .needsData(missing: 1))
    }

    @Test func `Three goals are enough, and some can't run together`() throws {
        var life = Life.tired
        for back in 0..<7 { life.weighings.append(Weighing(day: life.first.days(-back), kg: 90)) }
        for back in 1...9 { life.press(on: life.first.days(-3 * back), kg: 80, reps: 5, best: 92.5) }
        life.expenditure = 3_000
        let lift = try #require(start(life, .lift(exercise: life.bench), 97.5).goal)
        // 0.7% a week pulls against a lift at its peak, and 0.5% goes with it.
        #expect(start(life, .weight, 81, others: [lift]).check == .refused(.conflicts(with: lift.id)))
        let slow = try #require(start(life, .weight, 86, others: [lift]).goal)
        #expect(!slow.leads && lift.leads)
        #expect(start(life, .weight, 87, others: [slow]).check == .refused(.conflicts(with: slow.id)))
        let sleep = try #require(start(life, .sleep, 7.5, others: [lift, slow]).goal)
        let other = life.facts(life.first.addingTimeInterval(9 * 3_600))
        #expect(other.draft(.lift(exercise: UUID()), target: 50, others: [lift, slow, sleep]).check == .needsData(missing: 3))
        var ended = slow
        ended.end = .stopped(slow.startedOn)
        #expect(start(life, .weight, 87, others: [lift, ended, sleep]).check.canStart)
        #expect(start(life, .weight, 87, others: [lift, sleep, Goal(id: UUID(), kind: .run(meters: 5_000), startedOn: slow.startedOn, start: 1_600, target: 1_500, length: 8)]).check == .refused(.tooManyGoals))
    }
}

/// What a plan says about itself before and while it runs.
@Suite struct GoalOutlineTests {
    /// Three bench sessions behind them and the last one this morning.
    private var strong: Life {
        var life = Life()
        for back in [14, 7] { life.press(on: life.first.days(-back), kg: 80, reps: 5, best: 92.5) }
        life.points.append(StrengthPoint(id: UUID(), date: life.first.addingTimeInterval(9 * 3_600), topKg: 80, topReps: 5, oneRepMax: 92.5, volume: 400, confidence: .high))
        return life
    }

    private func evening(_ life: Life) -> GoalFacts { life.facts(life.first.addingTimeInterval(20 * 3_600)) }

    @Test func `A lift goal made in the evening starts today and counts the session from the morning`() throws {
        let life = strong, facts = evening(life), draft = facts.draft(.lift(exercise: life.bench), target: 100), goal = try #require(draft.goal)
        #expect(goal.startedOn == DayStamp(life.first, calendar: chicago))
        let plan = try #require(draft.plan), week = try #require(plan.current)
        #expect(week.number == 1 && week.done == 1 && week.toGo == 1)
        #expect(plan.todayStep?.isDone == true && plan.todayStep?.next == life.first.days(3))
        // A night needs its evening, so sleep still waits when it is late.
        var tired = Life.tired
        tired.points = life.points
        #expect(tired.facts(life.first.addingTimeInterval(23.5 * 3_600)).draft(.sleep, target: 7.5).goal?.startedOn == DayStamp(life.first.days(1), calendar: chicago))
    }

    @Test func `A lift waits a day when something else worked its muscle`() throws {
        var life = strong
        life.points.removeLast()
        life.press(on: life.first.days(-3), kg: 80, reps: 5, best: 92.5)
        var facts = evening(life)
        let goal = try #require(facts.draft(.lift(exercise: life.bench), target: 100).goal)
        #expect(goal.plan(facts).todayStep?.reason == .workingWeight)
        facts.lifts[life.bench]?.muscle = "chest"
        let today = facts.today
        facts.lifts[life.bench]?.muscleDays = [today]
        let step = try #require(goal.plan(facts).todayStep)
        #expect(step.reason == .muscleRest("chest") && step.reason.isRest && step.canTickOff && !step.isDone)
        #expect(step.next == life.first.days(1))
        // Someone who meant it as their session ticks it off, and the week counts it.
        var ticked = goal
        ticked.ticks = [today]
        #expect(ticked.plan(facts).current?.done == 1 && ticked.plan(facts).todayStep?.isDone == true)
    }

    @Test func `The outline has every week with its dates, its sessions and what the body should show`() throws {
        let life = strong, facts = evening(life), draft = facts.draft(.lift(exercise: life.bench), target: 100), plan = try #require(draft.plan), outline = try #require(draft.outline)
        #expect(outline.weeks.count == plan.weeks.count && outline.from == life.first)
        #expect(outline.to == life.first.days(plan.weeks.count * 7 - 1))
        for (one, next) in zip(outline.weeks, outline.weeks.dropFirst()) { #expect(next.from == one.to.days(1) && next.expected >= one.expected) }
        #expect(outline.weeks.filter(\.isMark).map(\.number) == plan.weeks.filter { $0.mark != nil }.map(\.number))
        #expect(outline.weeks.last?.expected == 100 && outline.nextMark?.number == 4)
        let first = try #require(outline.current)
        #expect(first.sessions.map(\.isDone) == [true, false] && first.sessions.compactMap(\.day) == [life.first, life.first.days(3)])
        #expect(outline.weeks.dropFirst().allSatisfy { $0.sessions.count == 2 && $0.sessions.allSatisfy { $0.day == nil && !$0.isDone } })
        // The heavy session gets heavier over the three weeks before a test.
        func heavy(_ week: GoalOutline.Week) -> Double { if case .sets(let sets) = week.sessions[0].picture { sets.last?.kg ?? 0 } else { 0 } }
        #expect(heavy(outline.weeks[0]) < heavy(outline.weeks[1]) && heavy(outline.weeks[1]) < heavy(outline.weeks[2]) && heavy(outline.weeks[2]) < heavy(outline.weeks[3]))
        #expect(outline.weeks[3].sessions.first?.reason == .test)
    }

    @Test func `A repeated week moves every date after it`() throws {
        var life = strong
        let goal = try #require(evening(life).draft(.lift(exercise: life.bench), target: 100).goal)
        // One session in the first week, two in the second.
        life.press(on: life.first.days(8), kg: 80, reps: 5, best: 93)
        life.press(on: life.first.days(11), kg: 80, reps: 5, best: 93)
        let facts = life.facts(life.first.days(15).addingTimeInterval(12 * 3_600)), plan = goal.plan(facts), outline = facts.outline(of: goal, plan)
        #expect(plan.weeks[0].result == .missed && plan.weeks.count == goal.length + 1)
        #expect(outline.weeks[0].sessions.isEmpty && outline.current?.number == 3)
        #expect(outline.to == life.first.days(plan.weeks.count * 7 - 1) && outline.weeks.last?.expected == 100)
    }

    @Test func `Long runs of later weeks grow with the plan`() throws {
        var life = Life()
        for back in [20, 14, 9, 4] { life.runs.append(RunRecord(id: UUID(), date: life.first.days(-back).addingTimeInterval(8 * 3_600), meters: 5_000, seconds: 1_650, source: .watch)) }
        let draft = life.facts(life.first.addingTimeInterval(9 * 3_600)).draft(.run(meters: 10_000), target: 3_350)
        let outline = try #require(draft.outline)
        func long(_ week: GoalOutline.Week) -> Double { if case .intervals(let parts) = week.sessions[2].picture { parts.compactMap(\.meters).reduce(0, +) } else { 0 } }
        #expect(outline.weeks[0].sessions.map(\.reason) == [.hardSession, .easySession, .longSession])
        #expect(long(outline.weeks[2]) > long(outline.weeks[0]))
    }
}
