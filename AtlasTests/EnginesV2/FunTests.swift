import Foundation
import Testing
@testable import Atlas

@Suite struct FunTests {
    private let now = at(2026, 12, 20, 12)
    private func fact(_ sport: Discipline, back: Int, minutes: Double = 60, hour: Int = 12, volume: Double? = nil, meters: Double? = nil, climbed: Double? = nil, sends: Int? = nil, song: String? = nil) -> SessionFacts {
        SessionFacts(id: UUID(), date: chicago.date(bySettingHour: hour, minute: 0, second: 0, of: now.days(-back))!, discipline: sport, minutes: minutes, volumeKg: volume, meters: meters, climbedMeters: climbed, sends: sends, song: song)
    }

    @Test func `Comparisons use the right unit`() {
        #expect(Comparison.of(13_000, .kilograms)?.landmark.id == "bus" && Comparison.of(13_000, .kilograms)?.count == 1)
        #expect(Comparison.of(8_848.86, .climbed).map { $0.landmark.id == "everest" && $0.count == 1 } == true)
        #expect(Comparison.of(42_195, .meters)?.landmark.id == "marathon")
        #expect(Comparison.of(5_000, .meters, swimming: true).map { $0.landmark.id == "alcatraz" && near($0.count, 2.07, 0.01) } == true)
        // 330 meters climbed are one Eiffel Tower and never 330 feet.
        #expect(near(Comparison.of(Units.metersPerFoot * 1_083, .climbed)?.count, 1, 0.001))
    }

    @Test func `Small or broken totals compare with nothing`() {
        for amount in [0, -5, 100, Double.nan, .infinity] { #expect(Comparison.of(amount, .kilograms) == nil) }
        #expect(Set(Comparison.landmarks.map(\.id)).count == Comparison.landmarks.count)
        #expect(Comparison.landmarks.allSatisfy { $0.amount > 0 && URL(string: $0.source)?.scheme == "https" })
    }

    @Test func `An empty look back has no slides`() {
        let year = DateInterval(start: at(2026, 1, 1), end: at(2027, 1, 1))
        #expect(Wrapped.build([], period: year, calendar: chicago) == .empty)
        #expect(Wrapped.build([fact(.lifting, back: 900)], period: year, calendar: chicago) == .empty)
        #expect(Wrapped.build([fact(.lifting, back: 1, minutes: 0)], period: year, calendar: chicago) == .empty)
    }

    @Test func `A look back leaves unknown numbers out`() {
        let month = DateInterval(start: at(2026, 12, 1), end: at(2027, 1, 1))
        let facts = [fact(.lifting, back: 1, volume: 8_000, song: "A"), fact(.lifting, back: 2, volume: 7_000, song: "A"), fact(.running, back: 2, minutes: 90, meters: 16_000, song: "B"), fact(.running, back: 25, minutes: 105)]
        let look = Wrapped.build(facts, period: month, calendar: chicago).value
        #expect(look?.sessions == 3 && look?.hours == 3.5 && look?.days == 2 && look?.volumeKg == 15_000 && look?.topSong == "A")
        #expect(look?.sends == nil && look?.climbedMeters == nil && look?.meters == [.running: 16_000])
        #expect(look?.sports.map(\.discipline) == [.lifting, .running] && look?.longest?.minutes == 90)
        #expect(near(look?.change, 1, 0.0001) && look?.comparisons.first?.landmark.id == "bus")
    }

    @Test func `The archetype follows the training`() {
        #expect(Archetype.of([], now: now, calendar: chicago) == nil)
        #expect(Archetype.of((0..<10).map { fact(.lifting, back: $0) }, now: now, calendar: chicago) == .powerhouse)
        #expect(Archetype.of((0..<12).map { fact([.swimming, .cycling, .running][$0 % 3], back: $0) }, now: now, calendar: chicago) == .tripleThreat)
        #expect(Archetype.of((0..<10).map { fact([.lifting, .running][$0 % 2], back: $0) }, now: now, calendar: chicago) == .hybrid)
    }

    @Test func `The ghost compares step by step`() {
        let ghost = Ghost(marks: [500, 1_000])
        #expect(ghost.lead(step: 1, total: 1_100) == 100 && ghost.lead(step: 2, total: 1_500) == nil)
        let past = [(meters: 1_000.0, seconds: 300.0), (2_000, 600)]
        #expect(Ghost.secondsAhead(meters: 1_500, seconds: 440, past: past) == 10 && Ghost.secondsAhead(meters: 3_000, seconds: 1, past: past) == nil)
    }

    @Test func `Challenges share places and compare with the usual week`() {
        let ranked = Challenge.ranked([.init(id: UUID(), name: "B", value: 3), .init(id: UUID(), name: "A", value: 3), .init(id: UUID(), name: "C", value: 1)])
        #expect(ranked.map(\.place) == [1, 1, 3] && ranked.map(\.entry.name) == ["A", "B", "C"])
        let week = Challenge(id: UUID(), title: "Week", metric: .shareOfUsualWeek, starts: now.addingTimeInterval(-604_800), ends: now)
        #expect(week.value([fact(.running, back: 1, minutes: 120)], usualWeekMinutes: 240, calendar: chicago) == 0.5)
        #expect(week.value([], usualWeekMinutes: nil, calendar: chicago) == nil && week.value([], usualWeekMinutes: 0, calendar: chicago) == nil)
        #expect(week.status(at: now) == .over)
    }

    @Test func `Deleting a session takes its badge back`() {
        let many = (0..<50).map { fact(.lifting, back: $0, volume: 2_000) }
        #expect(Set(Badge.earned(many, calendar: chicago).map(\.kind)) == [.firstSession, .sessions50, .volume100t])
        #expect(Badge.earned(Array(many.dropLast()), calendar: chicago).map(\.kind) == [.firstSession])
        #expect(Badge.earned([], calendar: chicago).isEmpty)
        #expect(Badge.earned([fact(.running, back: 40), fact(.running, back: 1)], calendar: chicago).contains { $0.kind == .comeback })
    }

    @Test func `A named badge needs the real thing`() throws {
        func day(_ back: Int) -> Date { now.addingTimeInterval(-Double(back) * 86_400) }
        let squat = UUID(), bench = UUID(), dead = UUID(), pull = UUID(), band = UUID(), press = UUID()
        let names = [squat: "Back Squat", bench: "Bench Press", dead: "Deadlift", pull: "Pull-Up", band: "Banded Pull Up", press: "Leg Press"]
        func set(_ exercise: UUID, _ pounds: Double, back: Int, reps: Int = 1, kind: SetKind = .normal, load: LoadKind = .external) -> StrengthSet {
            StrengthSet(workout: UUID(), exercise: exercise, date: day(back), kg: Units.kg(pounds: pounds), reps: reps, kind: kind, load: load)
        }
        var sources = Badge.Sources(names: names)
        func kinds() -> [Badge.Kind] { Badge.earned(from: sources).map(\.kind) }
        #expect(kinds().isEmpty)

        // 405, 225 and 365 make 995. A leg press, a warm-up and an estimate from eight reps don't fill the gap.
        sources.sets = [set(squat, 405, back: 9), set(bench, 225, back: 8, reps: 8), set(dead, 365, back: 7), set(press, 900, back: 6), set(bench, 245, back: 5, kind: .warmup)]
        #expect(kinds().isEmpty)
        sources.sets.append(set(bench, 230, back: 4))
        #expect(Badge.earned(from: sources) == [Badge(kind: .thousandPounds, earnedOn: day(4))])

        sources.sets = [set(band, 0, back: 9, load: .bodyweight), set(pull, 40, back: 8, load: .assisted), set(pull, 0, back: 7, reps: 0, load: .bodyweight)]
        #expect(kinds().isEmpty)
        sources.sets.append(set(pull, 0, back: 3, load: .bodyweight))
        #expect(Badge.earned(from: sources) == [Badge(kind: .firstPullUp, earnedOn: day(3))])

        sources = Badge.Sources(climbs: [(GradeScale.vScale, "V4", ClimbOutcome.send, 9), (.vScale, "V7", .attempt, 8), (.font, "6C", .flash, 7), (.yds, "5.13a", .send, 6)].map { scale, grade, outcome, back in
            ClimbEntry(id: UUID(), session: UUID(), date: day(back), scale: scale, grade: grade, outcome: outcome, attempts: 1) })
        #expect(Badge.earned(from: sources) == [Badge(kind: .firstV5, earnedOn: day(7))])

        func run(_ meters: Double, _ seconds: Double, back: Int, _ source: RunRecord.Source = .watch) -> RunRecord { RunRecord(id: UUID(), date: day(back), meters: meters, seconds: seconds, source: source) }
        sources = Badge.Sources(runs: [run(5_000, 1_190, back: 9, .manual), run(4_900, 1_150, back: 8), run(5_000, 1_200, back: 7)])
        #expect(kinds().isEmpty)
        sources.runs.append(run(5_010, 1_199, back: 2))
        #expect(kinds() == [.fiveKUnder20])

        // A faster test in another pool isn't progress.
        func test(_ long: Double, _ course: Course, back: Int) throws -> SwimTest { try SwimTest(date: day(back), long: .init(distance: 400, seconds: long, course: course), short: .init(distance: 200, seconds: 170, course: course)) }
        sources = Badge.Sources(swimTests: [try test(370, .scm, back: 90), try test(350, .scy, back: 40)])
        #expect(kinds().isEmpty)
        sources.swimTests.append(try test(360, .scm, back: 10))
        #expect(Badge.earned(from: sources) == [Badge(kind: .fasterSwimPace, earnedOn: day(10))])
    }

    @Test func `Thirty steady nights need thirty nights in a row`() {
        func nights(_ days: Range<Int>, _ minutes: (Int) -> Double) -> [Night] {
            days.map { back in
                let day = chicago.date(byAdding: .day, value: -back, to: chicago.startOfDay(for: now))!, start = day.addingTimeInterval(-3_600 + minutes(back) * 60)
                return Night(day: day, asleep: DateInterval(start: start, duration: 28_800), hours: 8)
            }
        }
        let steady = nights(0..<30) { Double($0 % 3) * 15 }
        #expect(Badge.steadySleep(steady, calendar: chicago) == chicago.startOfDay(for: now))
        #expect(Badge.steadySleep(steady.filter { $0.day != steady[12].day } + nights(30..<31) { _ in 0 }, calendar: chicago) == nil)
        #expect(Badge.steadySleep(nights(0..<30) { $0 % 2 == 0 ? 0 : 180 }, calendar: chicago) == nil)
        #expect(Badge.steadySleep([], calendar: chicago) == nil)
    }
}

@Suite struct AlertPlanTests {
    private let now = at(2026, 12, 20, 9)
    private func item(_ id: String, _ topic: AlertPlan.Topic, _ hours: Double, expires: Double? = nil) -> AlertPlan.Item {
        .init(id: id, topic: topic, fireAt: now.addingTimeInterval(hours * 3_600), expiresAt: expires.map { now.addingTimeInterval($0 * 3_600) })
    }
    private func plan(_ items: [AlertPlan.Item], delivered: [(topic: AlertPlan.Topic, id: String, date: Date)] = [], off: Set<AlertPlan.Topic> = [], inSession: Bool = false, quiet: ((Date) -> Date?)? = nil) -> AlertPlan {
        .make(items, delivered: delivered, off: off, now: now, inSession: inSession, calendar: chicago, quietEnd: quiet ?? { _ in nil })
    }

    @Test func `Four a day at most and the important ones first`() {
        let result = plan([item("n", .nudge, 1), item("f", .friend, 1), item("b", .bedtime, 12), item("c", .checkIn, 2), item("m", .coachMessage, 1), item("r", .morningBrief, 0.1)])
        #expect(Set(result.send.map(\.id)) == ["m", "c", "r", "b"] && result.skipped == ["n": .budget, "f": .budget])
    }

    @Test func `Timers always arrive`() {
        let timers = (0..<9).map { item("t\($0)", .restOver, Double($0) / 60) }
        #expect(plan(timers, inSession: true, quiet: { $0.addingTimeInterval(9_999) }).send.count == 9)
    }

    @Test func `Repeats, cooldowns and switches are respected`() {
        let result = plan([item("a", .friend, 1), item("a", .friend, 2), item("b", .friend, 1.5), item("c", .nudge, 1), item("d", .loadChange, 1), item("e", .bedtime, -2)],
                          delivered: [(.loadChange, "old", now.addingTimeInterval(-86_400))], off: [.nudge])
        #expect(result.send.map(\.id) == ["a"])
        #expect(result.skipped == ["b": .cooldown, "c": .turnedOff, "d": .cooldown, "e": .past])
        #expect(plan([item("a", .friend, 1)], delivered: [(.friend, "a", now.addingTimeInterval(-90_000))]).skipped == ["a": .duplicate])
    }

    @Test func `Quiet hours move an alert or drop it`() {
        let end = now.addingTimeInterval(5 * 3_600)
        let result = plan([item("late", .weeklyDigest, 1), item("old", .bedtime, 1, expires: 2)], quiet: { $0 < end ? end : nil })
        #expect(result.send.map(\.fireAt) == [end] && result.skipped == ["old": .expired])
        #expect(plan([item("now", .friend, 0)], inSession: true).skipped == ["now": .activeSession])
    }
}
