import Foundation
import Testing
@testable import Atlas

@Suite struct RunningEngineTests {
    private let now = at(2026, 12, 20, 12)
    private func run(_ meters: Double, _ seconds: Double, back: Int, _ source: RunRecord.Source = .gps, shoe: UUID? = nil) -> RunRecord {
        RunRecord(id: UUID(), date: now.days(-back), meters: meters, seconds: seconds, source: source, shoe: shoe)
    }

    /// Times from Daniels' published table for a VDOT of 50.
    @Test(arguments: [(5_000.0, 1_197.0), (10_000, 2_481), (21_097.5, 5_495), (42_195, 11_449)])
    func `VDOT agrees with the published table`(meters: Double, seconds: Double) {
        #expect(near(VDOT(meters: meters, seconds: seconds)?.value, 50, 0.15))
        #expect(near(VDOT(50).seconds(meters: meters), seconds, seconds * 0.003))
    }

    @Test func `Impossible runs have no VDOT`() {
        #expect(VDOT(meters: 400, seconds: 60) == nil && VDOT(meters: 5_000, seconds: 0) == nil && VDOT(meters: 10_000, seconds: 900) == nil)
    }

    @Test func `Training paces get faster with effort`() {
        let vdot = VDOT(50)
        // The table lists 4:15 for threshold, 3:55 for intervals and 4:31 for marathon pace.
        #expect(near(vdot.pace(.threshold).lowerBound, 255, 1) && vdot.pace(.interval).contains(235) && vdot.pace(.marathon).contains(271))
        #expect(vdot.pace(.easy).lowerBound > vdot.pace(.threshold).upperBound)
    }

    @Test func `Fitness today and race day are separate numbers`() {
        let race = run(10_000, 2_481, back: 10, .race)
        let runs = [race, run(16_000, 5_600, back: 5), run(5_000, 1_100, back: 3, .manual)]
        guard case .estimated(let today, let estimate) = RacePrediction.today(meters: 21_097.5, runs: runs, now: now) else { return #expect(Bool(false)) }
        // The typed run is faster and isn't measured, so it doesn't count.
        #expect(today.basis == race && near(today.seconds, 5_495, 20) && estimate.confidence == .high)
        #expect(today.low < today.seconds && today.high > today.seconds)
        let raceDay = RacePrediction.raceDay(from: today, meters: 21_097.5, race: now.days(70), now: now, weeklyGain: 0.1)
        #expect(raceDay!.seconds < today.seconds && raceDay!.seconds > today.seconds * 0.93)
        #expect(raceDay!.high - raceDay!.low > today.high - today.low)
        #expect(RacePrediction.raceDay(from: today, meters: 5_000, race: now.days(-1), now: now, weeklyGain: nil) == nil)
        #expect(RacePrediction.today(meters: 5_000, runs: [], now: now) == .empty)
    }

    @Test func `A far longer race is less certain`() {
        guard case .estimated(_, let estimate) = RacePrediction.today(meters: 42_195, runs: [run(5_000, 1_197, back: 2, .race)], now: now) else { return #expect(Bool(false)) }
        #expect(estimate.confidence == .low)
    }

    @Test func `Splits add up to the goal`() {
        let plan = SplitPlan.build(meters: 42_195, goal: 12_600, every: 1_000, negative: 0.02)!
        #expect(plan.splits.count == 43 && near(plan.total, 12_600, 0.001))
        let half = plan.splits.prefix(21).map(\.seconds).reduce(0, +), second = plan.splits[21..<42].map(\.seconds).reduce(0, +)
        #expect(near(half / second, 1.02, 0.003))
        let hill = SplitPlan.build(meters: 3_000, goal: 900, every: 1_000, grades: [0, 0.05, -0.05])!
        #expect(hill.splits[1].seconds > hill.splits[0].seconds && hill.splits[2].seconds < hill.splits[0].seconds && near(hill.total, 900, 0.001))
        #expect(SplitPlan.build(meters: 1_000, goal: 0, every: 100) == nil)
    }

    @Test func `Slopes and treadmills follow their equations`() {
        #expect(SplitPlan.cost(grade: 0) == 1 && near(SplitPlan.cost(grade: 0.1), 1.658, 0.001))
        #expect(near(Treadmill.flatKph(kph: 10, grade: 0.01), 10.45, 0.0001))
        #expect(Treadmill.flatKph(kph: 0, grade: 0) == nil && Treadmill.flatPace(kph: 12, grade: 0) == 300)
    }

    @Test func `Heat gives a range and warns when it is risky`() {
        #expect(near(HeatPace.dewPoint(celsius: 30, humidity: 70), 23.9, 0.1))
        // 85 and 70 degrees Fahrenheit: 2.5% on one chart and 8% on the other.
        let hot = HeatPace.adjust(celsius: Units.celsius(fahrenheit: 85), dewPoint: Units.celsius(fahrenheit: 70.1))
        #expect(near(hot.low, 0.025, 0.001) && hot.high == 0.08 && !hot.isRisky)
        #expect(HeatPace.adjust(celsius: 5, dewPoint: 0).high == 0)
        #expect(HeatPace.adjust(celsius: 36, dewPoint: 26).isRisky)
        #expect(hot.slowed(300).lowerBound > 300)
    }

    @Test func `Shoes wear out and rotate`() {
        let old = Shoe(name: "Daily", use: .daily, startKm: 500, limitKm: 650, price: 140), new = Shoe(name: "Fresh", use: .daily)
        let runs = [run(100_000, 30_000, back: 1, shoe: old.id), run(5_000, 1_500, back: 6, shoe: new.id)]
        #expect(old.wear(runs).km == 600 && old.wear(runs).needsLook && near(old.wear(runs).costPerKm, 0.2333, 0.001))
        #expect(new.wear([]).costPerKm == nil && new.wear([]).lastUsed == nil)
        #expect(Shoe.pick(for: .race, from: [old, new], runs: runs) == new)
        #expect(Shoe.pick(for: .daily, from: [], runs: runs) == nil)
    }

    @Test func `Fuel reminders come once after a gap`() {
        let plan = FuelSchedule(reminders: [.init(kind: .gel, every: .minutes(30), grams: 25), .init(kind: .drink, every: .meters(5_000))])
        #expect(plan.due(from: (1_700, 4_000), to: (1_790, 4_500)).isEmpty)
        #expect(plan.due(from: (1_790, 4_900), to: (1_801, 5_001)).map(\.kind) == [.gel, .drink])
        #expect(plan.due(from: (1_000, 1_000), to: (9_000, 26_000)).count == 2)
        #expect(plan.carbsPerHour(speed: 3) == 50)
    }

    @Test func `Zones use the reserve when the resting rate is known`() {
        let zones = HeartZones(maximum: 190, resting: 50, age: nil)!
        #expect(zones.limits == [120, 134, 148, 162, 176, 190] && zones.zone(150) == 3 && zones.zone(90) == 0 && zones.zone(200) == 5 && !zones.isEstimate)
        #expect(HeartZones(maximum: nil, resting: nil, age: 30)?.isEstimate == true && HeartZones(maximum: nil, resting: nil, age: nil) == nil)
        #expect(zones.seconds([(0, 150), (5, 150), (400, 165)]) == [3: 15])
    }

    @Test func `A trace counts time and distance from the start`() {
        func s(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
        let trace = EffortTrace.build(from: now, beats: [(s(15), 150), (s(5), 140), (s(-2), 90), (s(40), 160)],
                                      stretches: [(DateInterval(start: s(10), end: s(20)), 30), (DateInterval(start: now, end: s(10)), 25)])
        #expect(trace.map(\.seconds) == [5, 15, 40] && trace.map(\.heartRate) == [140, 150, 160])
        #expect(trace.map(\.meters) == [12.5, 40, 55])
        #expect(EffortTrace.build(from: now, beats: [(s(5), 120)], stretches: []).first?.meters == 0)
        // What a watch records: a beat every five seconds and a stretch every three.
        let run = EffortTrace.build(from: now, beats: (0...720).map { (s(Double($0) * 5), $0 < 420 ? 140 : 147) },
                                    stretches: (0..<1_200).map { (DateInterval(start: s(Double($0) * 3), duration: 3), 9) })
        #expect(near(Decoupling.percent(run), 4.76, 0.2))
        #expect(HeartZones(maximum: 190, resting: nil, age: nil)?.seconds(run.map { ($0.seconds, Int($0.heartRate)) }).values.reduce(0, +) == 3_600)
    }

    @Test func `Drift needs a long steady run`() {
        let steady = (0...3_600).map { (seconds: Double($0), meters: Double($0) * 3, heartRate: $0 < 2_100 ? 140.0 : 147.0) }
        #expect(near(Decoupling.percent(steady), 4.76, 0.2))
        #expect(Decoupling.percent(Array(steady.prefix(1_500))) == nil)
    }

    @Test func `Outer lanes are longer`() {
        #expect(Track.lap(lane: 1) == 400 && near(Track.lap(lane: 8), 453.66, 0.01))
        #expect(Track.laps([now, now.addingTimeInterval(80)], lane: 1).first?.pace == 200)
    }
}

@Suite struct SwimmingEngineTests {
    private let day = at(2026, 12, 1)

    @Test func `The test pace follows the two swims`() throws {
        let test = try SwimTest(date: day, long: .init(distance: 400, seconds: 360, course: .scy), short: .init(distance: 200, seconds: 170, course: .scy))
        #expect(test.pace == 95)
        #expect(test.zones.count == 5 && test.zones[3].fastest == 93 && test.zones[3].slowest == 96)
        #expect(test.retest(calendar: chicago) == at(2027, 1, 12))
        let custom = try SwimTest(date: day, long: .init(distance: 1_000, seconds: 1_000, course: .lcm), short: .init(distance: 100, seconds: 82, course: .lcm))
        #expect(near(custom.pace, 102, 0.001))
        #expect(SwimTest.history([test, custom], course: .scy).map(\.id) == [test.id])
    }

    @Test func `Different pools can't be mixed`() {
        #expect(throws: SwimTest.Problem.mixedCourses) { try SwimTest(date: day, long: .init(distance: 400, seconds: 360, course: .scy), short: .init(distance: 200, seconds: 170, course: .scm)) }
        #expect(throws: SwimTest.Problem.impossible) { try SwimTest(date: day, long: .init(distance: 400, seconds: 300, course: .scy), short: .init(distance: 200, seconds: 170, course: .scy)) }
        // A conversion is always marked as an estimate.
        guard case .estimated(let meters, _) = Course.scy.convert(100, to: .scm) else { return #expect(Bool(false)) }
        #expect(near(meters, 111, 0.001) && Course.scm.convert(60, to: .scm) == .ready(60))
        #expect(near(Course.scm.convert(100, to: .lcm).value, 102, 0.001))
    }

    @Test func `Send-offs land on fives`() {
        let set = SendOff.plan(reps: 10, distance: 100, pace: 95, minimumRest: 8)!
        #expect(set.interval == 105 && set.rest == 10 && set.total == 1_050)
        #expect(SendOff.plan(reps: 4, distance: 100, pace: 95, minimumRest: 10)?.interval == 105)
        #expect(set.next(startedAt: day, now: day.addingTimeInterval(104.2)).map { $0.rep == 1 && $0.seconds == 1 } == true)
        #expect(set.next(startedAt: day, now: day.addingTimeInterval(400)).map { $0.rep == 4 && $0.seconds == 20 } == true)
        #expect(set.next(startedAt: day, now: day.addingTimeInterval(1_050)) == nil)
    }

    @Test func `Drill and kick stay out of the stroke numbers`() {
        let lengths = [SwimLength(kind: .free, seconds: 20, strokes: 16), .init(kind: .free, seconds: 22, strokes: 18), .init(kind: .drill, seconds: 40, strokes: 9), .init(kind: .kick, seconds: 45, strokes: 0), .init(kind: .back, seconds: 24, strokes: 18)]
        let report = StrokeReport.of(lengths, stroke: .free, course: .scm)
        #expect(report?.swolf == 38 && report?.lengths == 2 && report?.excluded == 3 && near(report?.metersPerStroke, 50 / 34, 0.001))
        #expect(StrokeReport.of(lengths, stroke: .drill, course: .scm) == nil && StrokeReport.of([], stroke: .free, course: .scy) == nil)
        #expect(OpenWaterSwim(date: day, plannedMeters: 1_500, swumMeters: 1_620).drift.map { near($0, 0.08, 0.0001) } == true)
        #expect(OpenWaterSwim(date: day).drift == nil)
    }
}

@Suite struct TriathlonEngineTests {
    private let now = at(2026, 12, 20, 12)
    private func race(_ back: Int, _ priority: RacePriority, goal: Double? = nil) -> RaceEvent {
        RaceEvent(name: "Race", day: at(2026, 12, 20).days(back), distance: .olympic, priority: priority, goalSeconds: goal)
    }

    @Test(arguments: [(200, SeasonPhase.base), (60, .build), (20, .peak), (10, .taper), (0, .race), (-3, .recovery)])
    func `Phases count back from the main race`(days: Int, phase: SeasonPhase) {
        #expect(Season([race(days, .a, goal: 9_000)]).phase(on: now, calendar: chicago) == phase)
    }

    @Test func `Small races change little`() {
        #expect(Season([race(4, .c), race(60, .a)]).phase(on: now, calendar: chicago) == .build)
        #expect(Season([race(4, .b), race(60, .a)]).phase(on: now, calendar: chicago) == .taper)
        #expect(Season([]).phase(on: now, calendar: chicago) == nil && Season([race(400, .a)]).phase(on: now, calendar: chicago) == nil)
        #expect(Season([race(1, .a)]).volume(on: now, calendar: chicago) < 0.55 && Season([race(20, .a)]).volume(on: now, calendar: chicago) == 1)
        #expect(Season([race(0, .a)]).next(after: now, calendar: chicago) != nil)
    }

    @Test func `A budget keeps its total and shares the change`() {
        var budget = TriathlonBudget(goal: 9_000, distance: .olympic)!
        #expect(near(budget.total, 9_000, 0.001))
        let run = budget.seconds[.run]!
        let changed = budget.set(.t1, to: 240, keepTotal: true, locked: [.run])
        #expect(changed)
        #expect(near(budget.total, 9_000, 0.001) && budget.seconds[.run] == run && budget.seconds[.t1] == 240)
        let impossible = budget.set(.bike, to: 99_999, keepTotal: true)
        #expect(!impossible && near(budget.total, 9_000, 0.001))
        #expect(near(TriathlonBudget([.swim: 1_500, .t1: 120, .bike: 4_000, .t2: 60, .run: 2_700], distance: .olympic)?.targets?.bike, 36, 0.0001))
        #expect(TriathlonBudget(goal: 5_000, distance: .marathon) == nil)
    }

    @Test func `A brick keeps real transitions`() {
        func leg(_ sport: Discipline, _ from: Double, _ to: Double) -> Brick.Leg { .init(discipline: sport, start: now.addingTimeInterval(from), end: now.addingTimeInterval(to), meters: 5_000) }
        let brick = Brick([leg(.running, 5_080, 6_580), leg(.swimming, 0, 1_500), leg(.cycling, 1_620, 5_000)])!
        #expect(brick.t1 == 120 && brick.t2 == 80 && brick.total == 6_580 && brick.legs.map(\.discipline) == [.swimming, .cycling, .running])
        let ride = Brick([leg(.cycling, 0, 3_600), leg(.running, 3_660, 5_000)])!
        #expect(ride.t1 == nil && ride.t2 == 60 && ride.transitions == [60])
        #expect(Brick([leg(.cycling, 0, 3_600), leg(.running, 3_000, 5_000)]) == nil)
        #expect(Brick([leg(.cycling, 0, 3_600), leg(.running, 9_000, 9_500)]) == nil && Brick([leg(.running, 0, 10)]) == nil)
    }

    @Test func `The first mile compares with the rest`() {
        let splits = [(meters: 1_000.0, seconds: 330.0), (1_000, 320)] + Array(repeating: (meters: 1_000.0, seconds: 300.0), count: 6)
        #expect(near(Brick.firstMile(splits: splits), 0.085, 0.006))
        #expect(Brick.firstMile(splits: [(1_000, 300)]) == nil)
    }

    @Test func `Fuel flags follow the common limits`() {
        var plan = RaceFuelPlan.start(for: TriathlonBudget(goal: 18_000, distance: .half)!)
        #expect(plan.flags == [.needsMixedCarbs(.bike)])
        #expect(plan.totals.carbs > 200)
        plan.legs[1].carbs = 95
        plan.legs[1].fluidMl = 1_200
        plan.legs[0].caffeineMg = 450
        #expect(Set(plan.flags.map { "\($0)" }) == Set([RaceFuelPlan.Flag.needsMixedCarbs(.bike), .highCarbs(.run), .muchFluid(.run), .hardToDigestOnRun, .muchCaffeine].map { "\($0)" }))
    }

    @Test func `The two lists never share a tick`() {
        var list = RaceChecklist.template(.half)
        list.add("Fill bottles", to: .nightBefore)
        let night = list.list(.nightBefore).first { $0.title == "Fill bottles" }!
        list.mark(night.id, done: true, at: now)
        #expect(list.progress(.nightBefore).done == 1 && list.progress(.raceMorning).done == 0)
        #expect(list.list(.raceMorning).first { $0.title == "Fill bottles" }?.doneAt == nil)
        #expect(list.list(.raceMorning).prefix(2).allSatisfy { $0.isPinned })
        let chip = list.list(.raceMorning)[0]
        list.mark(chip.id, done: true, at: now)
        #expect(list.list(.raceMorning).last?.id == chip.id)
        list.reset(.raceMorning, at: now)
        #expect(list.progress(.raceMorning).done == 0 && list.progress(.nightBefore).done == 1)
        let copy = try! JSONDecoder().decode(RaceChecklist.self, from: JSONEncoder().encode(list))
        #expect(copy == list)
        #expect(!RaceChecklist.template(.marathon).items.contains { $0.title.contains("wetsuit") })
    }

    @Test func `Cadence and stride need steps for the whole run`() {
        let form = RunForm.of(steps: 5_100, meters: 6_000, seconds: 1_800)
        #expect(near(form?.cadence, 170, 0.0001) && near(form?.stride, 1.1765, 0.0001))
        #expect(RunForm.of(steps: 2_000, meters: 6_000, seconds: 1_800) == nil)
        #expect(RunForm.of(steps: 0, meters: 6_000, seconds: 1_800) == nil && RunForm.of(steps: 100, meters: 0, seconds: 60) == nil && RunForm.of(steps: 100, meters: 100, seconds: 0) == nil)
    }

    @Test func `A printed packing list keeps the two stages apart`() {
        let race = RaceEvent(name: "City Half", day: now, distance: .half, priority: .a, place: "Chicago", bib: "214")
        var list = RaceChecklist(items: [.init(title: "Pack shoes", stage: .nightBefore), .init(title: "Pack shoes", stage: .raceMorning)], race: race.id)
        list.mark(list.items[0].id, done: true, at: now)
        let sheet = PrintSheet.packing(list, race: race, day: "Sunday")
        #expect(sheet.text == "City Half\nSunday, Chicago, Bib 214\n\nNight before\n[x] Pack shoes\n\nRace morning\n[ ] Pack shoes")
        #expect(PrintSheet(title: "Empty", sections: []).isEmpty)
    }

    @Test func `Gear is due by distance or by time`() {
        var chain = GearItem(name: "Chain", kind: .chain, km: 2_400, everyKm: 3_000, everyDays: 365, addedOn: now.days(-100))
        #expect(near(chain.due(now: now), 0.8, 0.0001))
        chain.serviced(at: now)
        #expect(chain.due(now: now) == 0)
        #expect(GearItem(name: "Goggles", kind: .goggles, addedOn: now).due(now: now) == nil)
    }
}
