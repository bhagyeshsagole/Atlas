import Foundation
import Testing
@testable import Atlas

@Suite struct BodyResponseTests {
    private let today = at(2026, 12, 20)

    private func vital(_ vital: Vital, _ usual: Double, last: Double?, days: Int = 28, source: DataSource = .appleWatch, lastAgo: Int = 0) -> DailyVital {
        var readings = (1...days).filter { $0 > lastAgo }.map { Reading(vital: vital, source: source, day: today.days(-$0), value: usual + ($0.isMultiple(of: 2) ? 1 : -1)) }
        if let last { readings.append(Reading(vital: vital, source: source, day: today.days(-lastAgo), value: last)) }
        return DailyVital(readings, of: vital, asOf: today, calendar: chicago)
    }

    private func body(_ vitals: [DailyVital], sleeping: DailyVital? = nil, excluding: Set<Date> = [], isSick: Bool = false) -> ViewState<BodyResponse> {
        .of(vitals, sleepingPulse: sleeping, on: today, excluding: excluding, isSick: isSick)
    }

    @Test func `A usual morning is in the middle of all three measurements`() throws {
        let result = try #require(body([vital(.hrvSDNN, 60, last: 60), vital(.restingHeartRate, 50, last: 50), vital(.respiratoryRate, 14, last: 14)]).value)
        #expect(result.parts.map(\.sign) == [.hrv, .restingPulse, .breathing])
        #expect(result.parts.allSatisfy { near($0.position, 0.5, 0.03) && $0.reading == .normal })
        #expect(near(result.level, 0.5, 0.03) && result.lowest == nil)
    }

    @Test func `A high pulse and fast breathing are low, and slow breathing is only normal`() throws {
        func part(_ kind: Vital, _ usual: Double, _ last: Double) throws -> BodyResponse.Part { try #require(body([vital(kind, usual, last: last)]).value?.parts.first) }
        #expect(try part(.restingHeartRate, 50, 58).reading == .low)
        #expect(try part(.restingHeartRate, 50, 44).reading == .strong)
        #expect(try part(.respiratoryRate, 14, 20).reading == .low)
        #expect(try part(.respiratoryRate, 14, 9).position == 0.5)
        #expect(try part(.hrvSDNN, 60, 200).position == 1)
        #expect(try part(.hrvSDNN, 60, 5).position == 0)
    }

    @Test func `A strap's HRV fills the place and a watch's never joins it`() throws {
        let result = try #require(body([vital(.hrvSDNN, 60, last: 20), vital(.hrvRMSSD, 90, last: 90, source: .whoop)]).value)
        #expect(result.parts.count == 1 && result.parts[0].source == .whoop && result.parts[0].reading == .normal)
    }

    @Test func `A pulse from sleep is used only without a resting pulse`() throws {
        let sleeping = vital(.restingHeartRate, 47, last: 47, source: .other("com.garmin.connect.mobile"))
        #expect(body([], sleeping: sleeping).value?.parts.map(\.sign) == [.sleepingPulse])
        #expect(body([vital(.restingHeartRate, 52, last: 52)], sleeping: sleeping).value?.parts.map(\.sign) == [.restingPulse])
    }

    @Test func `Fewer than seven days say how many are missing`() {
        #expect(body([]) == .empty)
        #expect(body([vital(.hrvSDNN, 60, last: 60, days: 3)]) == .insufficientData(daysCollected: 3, required: 7))
        // One sign is known, so the shape has a middle, and the other one is still learning.
        let mixed = body([vital(.hrvSDNN, 60, last: 60, days: 4), vital(.restingHeartRate, 50, last: 50)]).value
        #expect(mixed?.parts.map(\.sign) == [.restingPulse])
        #expect(mixed?.learning == [.init(sign: .hrv, source: .appleWatch, daysLeft: 3)])
    }

    @Test func `A late sync shows the last morning with its date, for two days at most`() {
        guard case .stale(let old, let date) = body([vital(.hrvSDNN, 60, last: 60, lastAgo: 2)]) else { Issue.record("not stale"); return }
        #expect(old.parts.first?.day == today.days(-2) && date == today.days(-2))
        #expect(body([vital(.hrvSDNN, 60, last: 60, lastAgo: 3)]) == .empty)
    }

    @Test func `Sick days stay out of the usual and mark the day`() {
        let sick = Set((1...5).map { today.days(-$0) })
        let result = body([vital(.restingHeartRate, 50, last: 60, days: 11)], excluding: sick, isSick: true)
        #expect(result == .insufficientData(daysCollected: 6, required: 7))
        #expect(body([vital(.restingHeartRate, 50, last: 60)], excluding: sick, isSick: true).value?.isSick == true)
    }
}

private extension ViewState<BodyResponse> {
    static func of(_ vitals: [DailyVital], sleepingPulse: DailyVital?, on day: Date, excluding: Set<Date>, isSick: Bool) -> Self {
        BodyResponse.of(vitals, sleepingPulse: sleepingPulse, on: day, excluding: excluding, isSick: isSick, calendar: chicago)
    }
}

@Suite struct DayShapeTests {
    private let today = at(2026, 12, 20)
    private let target = FoodTarget(id: UUID(), since: DayStamp(.distantPast), kcal: 2_000, proteinG: 150)

    private func shape(_ change: (inout DayShape.Input) -> Void = { _ in }) -> DayShape {
        var input = DayShape.Input(day: today, target: target)
        change(&input)
        return DayShape(input)
    }

    private func energy(_ kcal: Double) -> DayShape.Corner { shape { $0.kcal = kcal }[.energy]! }

    @Test func `Energy fills up to the target, stays full for a while and empties again`() {
        #expect(near(energy(900).value, 0.5, 0.001) && !energy(900).isDone)
        #expect(energy(1_800).value == 1 && energy(1_800).isDone)
        #expect(energy(2_200).value == 1 && energy(2_200).isDone)
        #expect(near(energy(2_500).value, 0.5, 0.001) && energy(2_500).isOver && !energy(2_500).isDone)
        #expect(energy(2_800).value ?? 1 < 0.001 && energy(9_000).value == 0)
    }

    @Test func `Every meal lights more dots until the target`() {
        let values = stride(from: 50.0, through: 2_200, by: 50).map { energy($0).value ?? 0 }
        #expect(zip(values, values.dropFirst()).allSatisfy { $0 <= $1 })
    }

    @Test func `Nothing logged is unknown and never zero`() {
        let empty = shape()
        #expect(empty[.sleep]?.value == nil && empty[.energy]?.value == nil && empty[.protein]?.value == nil)
        #expect(empty.sentence == .nothingYet && !empty.isComplete)
        #expect(shape { $0.body = .insufficientData(daysCollected: 2, required: 7) }.sentence == .learning(daysLeft: 5))
    }

    @Test func `A day has three, four or five corners`() {
        #expect(shape().corners.map(\.kind) == [.sleep, .energy, .protein, .training, .goalStep])
        #expect(shape { $0.goal = .hidden }.corners.map(\.kind) == [.sleep, .energy, .protein, .training])
        #expect(shape { $0.tracksFood = false }.corners.map(\.kind) == [.sleep, .training, .goalStep])
        // Two corners make no shape, so the invitation comes back.
        #expect(shape { $0.tracksFood = false; $0.goal = .hidden }.corners.map(\.kind) == [.sleep, .training, .goalStep])
    }

    @Test func `A day is complete when everything it needed is done, and sleep doesn't count`() {
        func full(_ change: (inout DayShape.Input) -> Void = { _ in }) -> DayShape {
            shape { $0.sleepHours = 5.8; $0.kcal = 1_950; $0.proteinG = 146; $0.training = .trained; $0.goal = .steps(done: 1, all: 1); change(&$0) }
        }
        #expect(full().isComplete && full().sentence == .complete)
        #expect(!full { $0.kcal = 1_500 }.isComplete)
        #expect(!full { $0.kcal = 2_600 }.isComplete)
        #expect(!full { $0.goal = .steps(done: 0, all: 1) }.isComplete)
        #expect(!full { $0.training = .planned }.isComplete)
        #expect(full { $0.training = .open }.isComplete)
        #expect(full { $0.goal = .invitation }.isComplete)
    }

    @Test func `A rest day can't complete itself at midnight`() {
        let rest = shape { $0.tracksFood = false; $0.training = .rest; $0.goal = .steps(done: 0, all: 0) }
        #expect(rest[.training]?.value == 1 && rest[.goalStep]?.value == 1 && !rest.isComplete)
    }

    @Test func `The sentence says the most important thing`() {
        func sentence(_ change: (inout DayShape.Input) -> Void) -> DaySentence { shape { $0.sleepHours = 7.8; $0.kcal = 700; $0.proteinG = 40; $0.training = .planned; change(&$0) }.sentence }
        let low = BodyResponse(parts: [.init(sign: .hrv, position: 0.1, value: 40, usual: 60, source: .appleWatch, day: today)])
        #expect(sentence { $0.isSick = true; $0.body = .ready(low); $0.sleepHours = 3 } == .sick)
        #expect(sentence { $0.body = .ready(low); $0.sleepHours = 3 } == .bodyLow(.hrv))
        // Yesterday's reading says nothing about today.
        #expect(sentence { $0.body = .stale(low, lastUpdated: today.days(-1)); $0.sleepHours = 3 } == .shortNight(hours: 3))
        #expect(sentence { $0.proteinG = 120 } == .canClose(.protein))
        #expect(sentence { $0.usual = [.protein: 0.6, .energy: 0.4] } == .behind(.protein))
        #expect(sentence { $0.goal = .steps(done: 0, all: 1) } == .canClose(.goalStep))
        #expect(sentence { $0.training = .open } == .onTrack(open: 2))
        #expect(sentence { $0.recovery = .init(band: .easy, score: 40, drivers: [.init(kind: .hrv, effect: 0.4, value: nil, usual: nil, source: nil), .init(kind: .load, effect: -0.9, value: nil, usual: nil, source: nil)], confidence: .medium, isSingleSource: false) } == .easyDay(because: .load))
    }

    @Test func `The week's target and habits decide what a day is for`() {
        // 20 December 2026 is a Sunday, so its week began on the 14th.
        func kind(_ sessions: [Date], target: Int = 3, on day: Date? = nil, rest: Bool = false) -> TrainingDay { .of(day ?? today, sessions: sessions, target: target, mustRest: rest, calendar: chicago) }
        let two = [at(2026, 12, 14, 18), at(2026, 12, 16, 18)]
        #expect(kind(two + [at(2026, 12, 20, 9)]) == .trained)
        #expect(kind(two) == .planned)
        #expect(kind(two, target: 2) == .rest)
        #expect(kind([], on: at(2026, 12, 14)) == .open)
        #expect(kind([], target: 0) == .open)
        #expect(kind(two, rest: true) == .rest)
        let mondays = [7, 14, 21].map { at(2026, 12, 14, 18).days(-$0) }
        #expect(kind(mondays, on: at(2026, 12, 14)) == .planned)
        // A session after midnight belongs to the evening before.
        #expect(kind([at(2026, 12, 21, 1)]) == .trained)
    }

    @Test func `A new food target leaves old days alone`() {
        func day(_ month: Int, _ day: Int) -> DayStamp { DayStamp(at(2026, month, day), calendar: chicago) }
        let first = FoodTarget(id: UUID(), since: day(12, 1), kcal: 2_400, proteinG: 150), second = FoodTarget(id: UUID(), since: day(12, 10), kcal: 2_100, proteinG: 160)
        let all = [second, first]
        #expect(all.on(day(12, 9), current: second)?.target == first)
        #expect(all.on(day(12, 10), current: second)?.target == second)
        let old = all.on(day(11, 3), current: second)
        #expect(old?.target == first && old?.isAssumed == true)
        #expect([FoodTarget]().on(day(12, 1), current: nil) == nil)
    }

    @Test func `A day in the calendar needs something in it`() throws {
        #expect(MonthShapes.Small(shape { $0.goal = .invitation }, nil) == nil)
        #expect(MonthShapes.Small(shape { $0.training = .rest }, nil) == nil)
        let small = try #require(MonthShapes.Small(shape { $0.kcal = 900 }, nil))
        #expect(small.parts.keys.contains(.energy) && !small.parts.keys.contains(.sleep) && small.kinds.count == 5)
        #expect(MonthShapes.Small(shape { $0.training = .trained }, nil) != nil)
        #expect(MonthShapes.Small(shape(), BodyResponse(parts: [.init(sign: .hrv, position: 0.4, value: 1, usual: 1, source: .whoop, day: today)]))?.body == [.hrv: 0.4])
    }
}

@Suite struct PartActionTests {
    private func kinds(_ part: DayPart, _ change: (inout PartAction.Moment) -> Void = { _ in }) -> [PartAction.Kind] {
        var moment = PartAction.Moment(day: at(2026, 12, 20))
        change(&moment)
        let actions = PartAction.all(for: part, moment)
        #expect(actions.filter(\.isMain).count == 1 && actions.first?.isMain == true)
        #expect(Set(actions.map(\.kind)).count == actions.count)
        #expect(actions.allSatisfy { $0.day == moment.day && $0.part == part })
        return actions.map(\.kind)
    }

    @Test func `Everything from the old quick log has a place in the panels`() {
        let all = Set(DayPart.allCases.flatMap { kinds($0) { $0.hasMeals = true; $0.hasGoal = true; $0.checklist = UUID(); $0.sports = Discipline.allCases } })
        let old: [PartAction.Kind] = [.typeOrDictate, .logWorkout, .logMeal, .mealPhoto, .describeMeal, .logWeight, .journal, .hangTimer] + IntakeEntry.Kind.allCases.map(PartAction.Kind.intake) + Discipline.allCases.map(PartAction.Kind.start)
        #expect(old.allSatisfy(all.contains))
        let running = kinds(.training) { $0.isInSession = true }
        #expect(running.first == .resume && !running.contains(.emptySession) && !running.contains(.planSession))
        #expect(kinds(.training).prefix(3) == [.start(.lifting), .emptySession, .planSession])
    }

    @Test func `Drinks stay reachable when food tracking is off`() {
        #expect(kinds(.body) { $0.tracksFood = false }.contains(.intake(.water)))
        #expect(!kinds(.body).contains(.intake(.water)))
    }

    @Test func `A past day takes finished things only`() {
        let past = Set(DayPart.allCases.flatMap { kinds($0) { $0.isToday = false; $0.sports = [.running] } })
        #expect(past.isDisjoint(with: [.hangTimer, .start(.running), .resume, .bedtime, .typeOrDictate, .templates, .emptySession, .planSession]))
        #expect(past.isSuperset(of: [.logWorkout, .logMeal, .logNight, .logWeight, .journal]))
    }
}

@Suite struct DayWordsTests {
    @Test func `The sentence names what is still open`() {
        var input = DayShape.Input(day: at(2026, 12, 20))
        input.sleepHours = 8
        input.training = .planned
        input.goal = .steps(done: 0, all: 2)
        #expect(DayShape(input).openParts == ["training", "goal step"].formatted(.list(type: .and)))
        input.training = .trained
        #expect(DayShape(input).openParts == "goal step")
    }

    @Test func `The body in words says what is off with both numbers`() {
        func part(_ sign: BodyResponse.Sign, _ position: Double, _ value: Double, _ usual: Double) -> BodyResponse.Part { .init(sign: sign, position: position, value: value, usual: usual, source: .appleWatch, day: at(2026, 12, 20)) }
        let normal = BodyResponse(parts: [part(.hrv, 0.5, 62, 61), part(.restingPulse, 0.5, 51, 51), part(.breathing, 0.5, 14, 14)])
        #expect(normal.words == "\(["HRV", "resting pulse", "breathing"].formatted(.list(type: .and))) are at your normal.")
        let off = BodyResponse(parts: [part(.hrv, 0.1, 41, 61), part(.restingPulse, 0.5, 51, 51)])
        #expect(off.words == "HRV is lower than usual, 41 instead of 61. Resting pulse is at your normal.")
    }
}

#if DEBUG
@Suite struct ContractPreviewTests {
    @Test func `The previews show every number of corners and every sentence`() {
        let days = DayShape.previews
        #expect(Set(days.map(\.name)).count == days.count)
        #expect(Set(days.map(\.shape.corners.count)) == [3, 4, 5])
        func has(_ test: (DaySentence) -> Bool) -> Bool { days.contains { test($0.shape.sentence) } }
        #expect(has { $0 == .sick } && has { if case .bodyLow = $0 { true } else { false } } && has { if case .shortNight = $0 { true } else { false } } && has { if case .easyDay = $0 { true } else { false } })
        #expect(has { $0 == .complete } && has { if case .canClose = $0 { true } else { false } } && has { if case .behind = $0 { true } else { false } } && has { if case .onTrack = $0 { true } else { false } })
        #expect(has { if case .learning = $0 { true } else { false } } && has { $0 == .nothingYet })
        #expect(days.contains { $0.shape.isComplete } && days.contains { $0.shape[.energy]?.isOver == true } && days.contains { $0.shape.isTargetAssumed })
    }

    @Test func `The previews show one, two and three measurements and every other state`() {
        let bodies = BodyResponse.previews
        #expect(Set(bodies.compactMap { $0.state.value?.parts.count }) == [1, 2, 3])
        #expect(bodies.contains { $0.state.value?.learning.isEmpty == false } && bodies.contains { $0.state.value?.isSick == true })
        #expect(bodies.contains { if case .stale = $0.state { true } else { false } } && bodies.contains { $0.state == .empty })
    }

    @Test func `The previews show every goal, picture and mark`() {
        let plans = GoalPlan.previews.map(\.plan)
        let pictures = plans.compactMap(\.todayStep?.picture).map { switch $0 { case .night: 0; case .energyGap: 1; case .intervals: 2; case .sets: 3; case .weighIns: 4 } }
        #expect(Set(pictures) == [0, 1, 2, 3, 4])
        for plan in plans {
            #expect(plan.weeks.map(\.number) == Array(1...plan.weeks.count))
            #expect(plan.weeks.last?.mark != nil && plan.weeks.allSatisfy { $0.slots.count >= $0.needed })
        }
        #expect(plans.contains { $0.weeks.contains { $0.mark?.isReached == true } } && plans.contains { $0.weeks.contains(where: \.isRepeat) } && plans.contains(where: \.isComeback))
        #expect(plans.contains { $0.state != .active } && plans.contains { $0.todayStep?.isDone == true })
        #expect(MuscleMark.previews.count == 5 && LiftRank.previews.contains { $0.next == nil })
    }

    @Test func `A week knows its spare days and when it is lost`() {
        var week = GoalWeek(number: 1, slots: [.done, .done, .missed, .ahead, .ahead, .ahead, .ahead], needed: 5)
        #expect(week.done == 2 && week.toGo == 3 && week.spare == 1 && !week.isLost)
        week.slots = [.done, .missed, .missed, .missed, .ahead, .ahead, .ahead]
        #expect(week.isLost && week.spare == 0)
        #expect(GoalMark(expected: 80, measured: 79.8, isLowerBetter: true).isReached)
        #expect(!GoalMark(expected: 80, isLowerBetter: true).isReached)
    }

    @Test func `Months have gaps where nothing is known`() {
        let month = MonthShapes.preview(), last = MonthShapes.preview(monthsAgo: 1)
        #expect(month.days.count == 13 && last.days.count == 29)
        #expect(month.days.values.contains { $0.parts[.sleep] == nil } && month.days.values.contains(where: \.isComplete))
    }

    @Test func `Each action that has a page opens it`() {
        #expect(PartAction.preview(.training).first?.route == .open(.startWorkout(type: "lift")))
        #expect(PartAction.preview(.energy).first?.route == .open(.logMeal))
        #expect(PartAction.preview(.goalStep).first?.route == nil)
    }
}
#endif
