import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-231…F-263 periods, totals and streaks")
struct TrainingPeriodTests {
    /// A United States calendar, where weeks start on Sunday.
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func period(_ length: TrainingPeriod.Length, _ anchor: Date) -> TrainingPeriod {
        TrainingPeriod(length: length, anchor: anchor, calendar: calendar)
    }

    @Test("A week runs from Monday, and Sunday belongs to the week before")
    func week() {
        let week = period(.week, at(2026, 12, 27, 22)).interval()
        #expect(week.start == at(2026, 12, 21) && week.end == at(2026, 12, 28))
    }

    @Test("Bars cover the period once, without gaps", arguments: TrainingPeriod.Length.allCases)
    func bars(length: TrainingPeriod.Length) {
        let now = at(2026, 12, 23, 12)
        let period = period(length, now)
        let bars = period.bars(now: now)
        #expect(bars.count == [.week: 7, .month: 5, .year: 12, .overall: 12][length])
        #expect(bars.first?.start == period.interval(now: now).start && bars.last?.end == period.interval(now: now).end)
        #expect(zip(bars, bars.dropFirst()).allSatisfy { $0.end == $1.start })
        #expect(bars.filter { $0.covers(bars[1].start) }.count == 1)
    }

    @Test("Days keep their length when the clocks change")
    func clocks() {
        let bars = period(.week, at(2026, 3, 8, 12)).bars()
        #expect(bars.last?.duration == 23 * 3_600 && bars.last?.end == at(2026, 3, 9))
    }

    @Test("Paging stops at today and at the oldest day that was loaded")
    func paging() {
        let now = at(2026, 12, 23, 12)
        let loaded = ProgressViewModel.loadedFrom(now: now, calendar: calendar)
        #expect(loaded == at(2025, 12, 1))
        #expect(!period(.month, now).canGoForward(now: now))
        #expect(period(.month, at(2026, 11, 30)).canGoForward(now: now))
        #expect(period(.month, at(2026, 1, 31)).moved(by: 1).anchor == at(2026, 2, 1))
        #expect(period(.month, at(2026, 1, 5)).canGoBack(loadedFrom: loaded))
        #expect(!period(.month, at(2025, 12, 5)).canGoBack(loadedFrom: loaded))
        #expect(!period(.overall, now).canGoBack(loadedFrom: loaded) && !period(.overall, now).canGoForward(now: now))
    }

    @Test("The month grid starts on Monday")
    func grid() {
        let december = calendar.monthGrid(of: at(2026, 12, 23))
        #expect(december.blanks == 1 && december.days.count == 31 && december.days.first == at(2026, 12, 1))
        #expect(calendar.monthGrid(of: at(2026, 2, 10)).blanks == 6)
        #expect(calendar.monthGrid(of: at(2026, 6, 10)).blanks == 0)
    }

    // MARK: - Streak

    @Test("A streak starts on a Monday, and its entries are counted from there")
    func streak() {
        let dates = [at(2026, 12, 22), at(2026, 12, 20), at(2026, 12, 15), at(2026, 12, 14), at(2026, 12, 9), at(2026, 11, 26)]
        let streak = WeekStreak(dates, now: at(2026, 12, 23), calendar: calendar)
        #expect(streak.weeks == 3 && streak.since == at(2026, 12, 7))
        #expect(streak.entries == 5 && streak.bestWeek == 3 && streak.weeksToContinue == 2)
    }

    @Test("On a Monday before training the count is zero, with no start date, and it says what can be continued")
    func mondayMorning() {
        let streak = WeekStreak([at(2026, 12, 20), at(2026, 12, 9)], now: at(2026, 12, 21, 7), calendar: calendar)
        #expect(streak.weeks == 0 && streak.since == nil && streak.entries == 0 && streak.perWeek == 0)
        #expect(streak.weeksToContinue == 2)
        #expect(WeekStreak([], now: at(2026, 12, 21), calendar: calendar).weeksToContinue == 0)
    }

    @Test("The streak agrees with the dashboard")
    func sameRule() {
        for days in [[0], [0, -7], [-7, -14], [0, -14], [0, -6, -13, -20]] {
            let now = at(2026, 12, 23, 12)
            let workouts = days.map { ProgressWorkout.fixture(startedAt: calendar.date(byAdding: .day, value: $0, to: now)!) }
            #expect(WeekStreak(workouts.map(\.startedAt), now: now, calendar: calendar).weeks
                == ProgressViewModel.consecutiveWorkoutWeekStreak(workouts: workouts, referenceDate: now, calendar: calendar))
        }
    }

    // MARK: - Weekly targets

    @Test("Cycling counts, and HIIT counts once")
    func targets() {
        func row(_ type: String, _ subtype: String? = nil) -> WorkoutRow {
            WorkoutRow(id: UUID(), user_id: UUID(), workout_type: type, workout_subtype: subtype, started_at: "", ended_at: nil)
        }
        let week = [row("lift"), row("lift", "hiit"), row("cycle"), row("run"), row("yoga")]
        let strength = TrackedWorkoutEntry(type: .strength, weeklyTarget: 4)
        let hiit = TrackedWorkoutEntry(type: .hiit, weeklyTarget: 1)
        #expect(TrackedWorkoutEntry(type: .cycling, weeklyTarget: 1).completed(in: week, tracked: []) == 1)
        #expect(strength.completed(in: week, tracked: [strength]) == 2)
        #expect(strength.completed(in: week, tracked: [strength, hiit]) == 1)
        #expect(hiit.completed(in: week, tracked: [strength, hiit]) == 1)
    }

    // MARK: - Loaded history

    @Test("Saved runs keep their distance without Apple Health, and an older month fills in when it is opened")
    func history() async throws {
        let account = UUID(), server = StubServer()
        defer { server.close() }
        server.signIn(account)
        for table in ["pr_goals", "run_goals"] { server.on("/rest/v1/" + table) { _ in .json(200, "[]") } }
        let recent = UUID(), old = UUID()
        let month = Calendar.current.date(byAdding: .month, value: -20, to: .now)!
        @Sendable func row(_ id: UUID, _ type: String, _ date: Date, run: String = "null") -> String {
            #"{"id":"\#(id)","user_id":"\#(account)","workout_type":"\#(type)","started_at":"\#(date.formatted(.iso8601))","duration_seconds":1500,"run_details":\#(run),"workout_sets":[]}"#
        }
        server.on("/rest/v1/workouts") { _ in
            .json(200, "[" + row(recent, "run", .now, run: #"{"distance_km":5,"avg_pace_sec_per_km":300}"#) + "]")
        }
        let progress = ProgressViewModel(supabase: server.client())
        await progress.load(userId: account)
        #expect(progress.runStats(for: recent)?.distanceKm == 5)
        #expect(progress.totals(of: progress.workouts) == [ActivityTotal(type: "run", workouts: 1, minutes: 25, distanceKm: 5, paceSecPerKm: 300)])

        server.on("/rest/v1/workouts") { _ in .json(503, "{}") }
        await progress.loadMonthIfNeeded(month, userId: account)
        #expect(progress.failedMonths.count == 1 && progress.workouts.count == 1)

        server.on("/rest/v1/workouts") { _ in .json(200, "[" + row(old, "lift", month) + "]") }
        await progress.loadMonthIfNeeded(month, userId: account)
        #expect(progress.failedMonths.isEmpty && progress.workouts.map(\.id) == [recent, old])
        #expect(progress.months().count == 13)

        server.on("/rest/v1/workouts") { _ in .json(200, "[" + row(recent, "run", .now) + "]") }
        await progress.load(userId: account)
        #expect(progress.workouts.map(\.id) == [recent, old], "A refresh keeps the month that was opened")
    }
}
