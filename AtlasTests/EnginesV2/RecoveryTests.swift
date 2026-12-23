import Foundation
import Testing
@testable import Atlas

@Suite struct RecoveryEngineTests {
    private let today = at(2026, 12, 20)

    private func vital(_ vital: Vital, _ values: [Double], source: DataSource = .appleWatch, last: Double? = nil) -> DailyVital {
        var readings = values.enumerated().map { Reading(vital: vital, source: source, day: today.days(-values.count + $0.offset), value: $0.element) }
        if let last { readings.append(Reading(vital: vital, source: source, day: today, value: last)) }
        return DailyVital(readings, of: vital, asOf: today, calendar: chicago)
    }

    @Test func `The two kinds of HRV never mix`() {
        let readings = (1...20).flatMap { day in
            [Reading(vital: .hrvSDNN, source: .appleWatch, day: today.days(-day), value: 60), Reading(vital: .hrvRMSSD, source: .whoop, day: today.days(-day), value: 90)]
        }
        #expect(DailyVital(readings, of: .hrvSDNN, asOf: today, calendar: chicago).days.allSatisfy { $0.value == 60 && $0.source == .appleWatch })
        #expect(DailyVital(readings, of: .hrvRMSSD, asOf: today, calendar: chicago).days.allSatisfy { $0.value == 90 && $0.source == .whoop })
    }

    @Test func `One device leads and the other only fills holes`() {
        var readings = (1...20).filter { $0 != 5 }.map { Reading(vital: .restingHeartRate, source: .whoop, day: today.days(-$0), value: 50) }
        readings += (1...8).map { Reading(vital: .restingHeartRate, source: .appleWatch, day: today.days(-$0), value: 58) }
        let daily = DailyVital(readings, of: .restingHeartRate, asOf: today, calendar: chicago)
        #expect(daily.primary == .whoop)
        #expect(daily.days.count == 20)
        #expect(daily.days.filter(\.isSubstitute).map(\.day) == [today.days(-5)])
        // The substitute stays out of the baseline.
        #expect(Baseline(daily, before: today, calendar: chicago)?.count == 19)
        #expect(DailyVital(readings, of: .restingHeartRate, preferring: .appleWatch, asOf: today, calendar: chicago).primary == .appleWatch)
    }

    @Test func `A baseline needs seven days and leaves today and sick days out`() {
        #expect(Baseline(vital(.restingHeartRate, Array(repeating: 50, count: 6)), before: today, calendar: chicago) == nil)
        let daily = vital(.restingHeartRate, Array(repeating: 50, count: 10) + [90, 90], last: 200)
        #expect(Baseline(daily, before: today, excluding: [today.days(-1), today.days(-2)], calendar: chicago)?.center == 50)
        #expect(Baseline(daily, before: today, window: 14, calendar: chicago)!.center > 50)
    }

    @Test func `Missing data is a state and never a score`() {
        #expect(RecoveryScore.assess(.init(vitals: []), on: today, calendar: chicago) == .empty)
        let few = RecoveryScore.assess(.init(vitals: [vital(.hrvSDNN, [60, 61, 59], last: 60)]), on: today, calendar: chicago)
        #expect(few == .insufficientData(daysCollected: 3, required: 7))
    }

    @Test func `One low value is common and two are a reason to go easy`() {
        let hrv = (0..<28).map { 60 + Double($0 % 5) - 2 }, heart = (0..<28).map { 50 + Double($0 % 3) - 1 }
        func band(_ a: Double, _ b: Double, sleep: Double) -> RecoveryScore? {
            RecoveryScore.assess(.init(vitals: [vital(.hrvSDNN, hrv, last: a), vital(.restingHeartRate, heart, last: b), vital(.sleepHours, Array(repeating: 8, count: 28), last: sleep)]), on: today, calendar: chicago).value
        }
        #expect(band(61, 50, sleep: 8)?.band == .ready)
        #expect(band(52, 50, sleep: 8)?.band == .steady)
        #expect(band(48, 58, sleep: 5)?.band == .easy)
        #expect(band(61, 50, sleep: 8)?.confidence == .high)
        #expect(band(48, 58, sleep: 5)?.score.map { $0 % 5 } == 0)
    }

    @Test func `A sick day has no score`() {
        let result = RecoveryScore.assess(.init(vitals: [], isSick: true), on: today, calendar: chicago).value
        #expect(result?.band == .rest && result?.score == nil)
    }

    @Test func `One workout from two devices counts once`() {
        let start = at(2026, 12, 19, 17)
        let watch = RecordedSession(id: UUID(), type: "run", source: .appleWatch, start: start, end: start.addingTimeInterval(3_000), distanceKm: 8)
        let strap = RecordedSession(id: UUID(), type: "other", source: .whoop, start: start.addingTimeInterval(60), end: start.addingTimeInterval(3_100), energyKcal: 600, distanceKm: 7)
        let later = RecordedSession(id: UUID(), type: "run", source: .appleWatch, start: start.addingTimeInterval(9_000), end: start.addingTimeInterval(10_000))
        let merged = SessionMerge.merge([strap, later, watch])
        #expect(merged.count == 2)
        #expect(merged[0].session.id == watch.id && merged[0].session.distanceKm == 8 && merged[0].session.energyKcal == 600)
        #expect(Set(merged[0].sources) == [.appleWatch, .whoop])
    }

    @Test func `A session after midnight belongs to the evening before`() {
        #expect(AthleteDay.of(at(2026, 12, 20, 1), calendar: chicago) == at(2026, 12, 19))
        #expect(AthleteDay.of(at(2026, 12, 20, 5), calendar: chicago) == at(2026, 12, 20))
        // The clock jumps from 2 to 3 on this day.
        #expect(AthleteDay.of(at(2026, 3, 8, 3, 30), calendar: chicago) == at(2026, 3, 7))
    }

    @Test func `Sleep debt is paid back and never saved up`() {
        func night(_ back: Int, _ hours: Double, bed: Int = 23) -> Night {
            let start = chicago.date(bySettingHour: bed, minute: 0, second: 0, of: today.days(-back - 1))!
            return Night(day: today.days(-back), asleep: DateInterval(start: start, duration: hours * 3_600), hours: hours)
        }
        let balance = SleepBalance.of([night(5, 10), night(4, 10), night(3, 6), night(2, 7), night(1, 9), night(0, 8)], need: 8, asOf: today, calendar: chicago).value
        #expect(balance?.debtHours == 2)
        #expect(balance?.missingNights == 8)
        #expect(balance?.isConsistent == true)
        #expect(SleepBalance.of([night(0, 8)], need: 8, asOf: today, calendar: chicago) == .insufficientData(daysCollected: 1, required: 5))
    }

    @Test func `Bedtimes on both sides of midnight are close`() {
        let nights = (0..<6).map { index -> Night in
            let base = today.days(-index)
            let start = index % 2 == 0 ? base.addingTimeInterval(-600) : base.addingTimeInterval(600)
            return Night(day: base, asleep: DateInterval(start: start, duration: 8 * 3_600), hours: 8)
        }
        #expect(near(SleepBalance.of(nights, need: 8, asOf: today, calendar: chicago).value?.bedtimeSpread.map(Double.init), 10, 1))
    }

    @Test func `A tag needs five days on each side and counts the next morning`() {
        let mornings = (0..<20).map { Reading(vital: .hrvSDNN, source: .appleWatch, day: today.days(-$0), value: $0 % 3 == 0 ? 50 + Double($0 % 2) : 60 + Double($0 % 2)) }
        let daily = DailyVital(mornings, of: .hrvSDNN, asOf: today, calendar: chicago)
        let entries = stride(from: 0, to: 20, by: 3).map { JournalEntry(day: today.days(-$0 - 1), tag: .alcohol) }
        let journaled = Set((0...21).map { today.days(-$0) })
        let pattern = TagPattern.find(.alcohol, in: entries, journaled: journaled, against: daily, calendar: chicago).value
        #expect(near(pattern?.difference, -10, 0.6) && pattern?.isClear == true && pattern?.withTag == 7)
        // Days without a journal are unknown.
        #expect(TagPattern.find(.alcohol, in: entries, journaled: Set(entries.map(\.day)), against: daily, calendar: chicago) == .insufficientData(daysCollected: 0, required: 5))
    }

    @Test func `Sick weeks pause a streak`() {
        let monday = at(2026, 12, 14)
        let trained = [monday.days(1), monday.days(-6), monday.days(-20)]
        #expect(PausableStreak.weeks(trained, now: monday.days(2), calendar: chicago) == 2)
        let sick = AthleteMode(id: UUID(), kind: .sick, start: monday.days(-14), end: monday.days(-8))
        #expect(PausableStreak.weeks(trained, modes: [sick], now: monday.days(2), calendar: chicago) == 3)
        #expect([sick].baselineGaps(through: monday, calendar: chicago).count == 7)
    }

    @Test func `An injury softens only sessions that load it`() {
        let modes = [AthleteMode(id: UUID(), kind: .injury(.fingers), start: today.days(-2))]
        #expect(modes.change(for: .hangboard, on: today, calendar: chicago) == .soften(.fingers))
        #expect(modes.change(for: .speedRun, on: today, calendar: chicago) == nil)
        #expect(!modes[0].changesBaseline)
    }
}

@Suite struct LoadEngineTests {
    private let now = at(2026, 12, 20, 12)
    private func session(_ sport: Discipline, hoursAgo: Double, minutes: Double = 60, effort: Double? = 6, sets: [LoadRegion: Double] = [:]) -> SessionLoad {
        SessionLoad(id: UUID(), discipline: sport, start: now.addingTimeInterval(-hoursAgo * 3_600), minutes: minutes, effort: effort, sets: sets)
    }

    @Test func `Load needs four weeks and compares with the weeks before`() {
        #expect(LoadTrend.of([], now: now, calendar: chicago) == .empty)
        #expect(LoadTrend.of([session(.running, hoursAgo: 240)], now: now, calendar: chicago) == .insufficientData(daysCollected: 10, required: 28))
        let steady = (0..<36).map { session(.running, hoursAgo: Double($0) * 24 + 1) }
        let trend = LoadTrend.of(steady, now: now, calendar: chicago).value
        #expect(trend?.change == .usual && near(trend?.difference, 0, 0.01) && trend?.week == 7 * 360)
        let spike = LoadTrend.of(steady + [session(.lifting, hoursAgo: 5, minutes: 300, effort: 8)], now: now, calendar: chicago).value
        #expect(spike?.change == .muchHigher)
    }

    @Test func `A missing rating makes the load an estimate`() {
        let steady = (0..<30).map { session(.cycling, hoursAgo: Double($0) * 24 + 1, effort: nil) }
        guard case .estimated = LoadTrend.of(steady, now: now, calendar: chicago) else { return #expect(Bool(false), "Expected an estimate") }
    }

    @Test func `Heavy squats warn before speed work and bouldering before deadlifts`() {
        let easyRuns = (2..<9).map { session(.running, hoursAgo: Double($0) * 48, minutes: 30, effort: 3) }
        let squats = session(.lifting, hoursAgo: 20, minutes: 75, effort: 9, sets: [.legs: 14])
        let found = Interference.check(.speedRun, after: easyRuns + [squats], now: now)
        #expect(found.first?.region == .legs && found.first?.sourceDiscipline == .lifting && near(found.first?.hoursToWait, 28, 0.01))
        #expect(Interference.check(.easyRun, after: easyRuns + [squats], now: now).isEmpty)

        let climbs = (2..<9).map { session(.bouldering, hoursAgo: Double($0) * 48, minutes: 40, effort: 4) } + [session(.bouldering, hoursAgo: 14, minutes: 120, effort: 9)]
        #expect(Set(Interference.check(.heavyPull, after: climbs, now: now).map(\.region)) == [.grip, .pull])
        #expect(Interference.check(.heavyPull, after: [climbs.last!], now: now).isEmpty)
    }

    @Test func `Swimming loads the shoulders`() {
        #expect(session(.swimming, hoursAgo: 1).regions[.shoulders]! > session(.running, hoursAgo: 1).regions[.shoulders] ?? 0)
        #expect(session(.lifting, hoursAgo: 1).regions.isEmpty)
    }
}

@Suite struct DisciplineTests {
    @Test func `Turning a sport off hides it on Home and keeps its history`() {
        struct Card: Equatable { let name: String; let sport: Discipline? }
        let history = [Card(name: "Swim", sport: .swimming), Card(name: "Lift", sport: .lifting), Card(name: "Sleep", sport: nil)]
        var active = ActiveDisciplines([.lifting])
        #expect(active.home(history, sport: \.sport).map(\.name) == ["Lift", "Sleep"])
        #expect(history.count == 3)
        active.set(.triathlon, on: true)
        #expect(active.shows(.swimming) && active.shows(.running) && !active.shows(.bouldering))
        active.set(.triathlon, on: false)
        active.set(.lifting, on: false)
        #expect(active.chosen == [.lifting])
        #expect(ActiveDisciplines([]) == .all)
    }

    @Test func `The choice is saved by account`() {
        let defaults = UserDefaults(suiteName: "discipline.\(UUID())")!, me = UUID()
        ActiveDisciplines([.running]).save(for: me, in: defaults)
        #expect(ActiveDisciplines.saved(for: me, in: defaults).chosen == [.running])
        #expect(ActiveDisciplines.saved(for: UUID(), in: defaults) == .all)
    }

    @Test func `Stored workout types map to a sport`() {
        #expect(Discipline(workoutType: "climb", subtype: "top_rope") == .ropeClimbing)
        #expect(Discipline(workoutType: "climb") == .bouldering)
        #expect(Discipline(workoutType: "other", subtype: "cycling") == .cycling)
        #expect(Discipline(workoutType: "stretch") == nil)
    }

    @Test func `A failed load keeps the last value`() {
        let old = ViewState.ready(5)
        #expect(old.failing(with: .offline, lastUpdated: nil) == .offline(5))
        #expect(old.failing(with: .tryLater, lastUpdated: .distantPast) == .stale(5, lastUpdated: .distantPast))
        #expect(ViewState<Int>.loading.failing(with: .tryLater, lastUpdated: nil) == .failed(.tryLater))
        #expect(ViewState<Int>.insufficientData(daysCollected: 2, required: 7).value == nil)
    }

    @Test func `Conversions are exact`() {
        #expect(near(Units.kg(pounds: 225), 102.058, 0.001))
        #expect(near(Units.pacePerKm(perMile: 480), 298.26, 0.01))
        #expect(Units.fahrenheit(celsius: 100) == 212)
        #expect(Units.kph(pacePerKm: 0) == nil)
        #expect(Units.clock(3_725) == "1:02:05" && Units.clock(65) == "1:05" && Units.clock(.nan).isEmpty)
    }
}
