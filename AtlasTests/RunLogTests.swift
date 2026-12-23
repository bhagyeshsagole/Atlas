import Foundation
import Testing
@testable import Atlas

@Suite("F-252…F-261 runs and running goals")
struct RunLogTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()
    private let us = Locale(identifier: "en_US"), germany = Locale(identifier: "de_DE")

    /// Wednesday, December 23 at noon.
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12))! }

    private func run(daysAgo: Double, km: Double? = nil, minutes: Double = 30, id: UUID = UUID()) -> RunLog.Run {
        .init(id: id, start: now.addingTimeInterval(-daysAgo * 86_400), seconds: Int(minutes * 60), km: km,
              paceSecPerKm: km.map { Int(minutes * 60 / $0) })
    }

    private func goal(_ type: RunGoalType, km: Double? = nil, seconds: Int? = nil, pace: Int? = nil) -> RunGoal {
        RunGoal(id: UUID(), type: type, targetDistanceKm: km, targetDurationSeconds: seconds, targetPaceSecPerKm: pace,
                paceBasis: nil, paceBasisValue: nil)
    }

    @Test("Two recordings of one run count once, also across a minute, and the one with a distance stays")
    func duplicates() {
        let watch = run(daysAgo: 1, km: 5)
        let phone = RunLog.Run(id: UUID(), start: watch.start.addingTimeInterval(61), seconds: 1_800)
        let log = RunLog([phone, watch, run(daysAgo: 2, km: 3)], calendar: calendar)
        #expect(log.runs.count == 2 && log.runs.first == watch)
    }

    @Test("Goals count the week, month or year they name")
    func goals() throws {
        // Monday, last Sunday, December 1 and January.
        let log = RunLog([run(daysAgo: 2, km: 5), run(daysAgo: 3, km: 8), run(daysAgo: 22, km: 10), run(daysAgo: 340, km: 21, minutes: 120)],
                         calendar: calendar)
        func current(_ goal: RunGoal) throws -> Double { try #require(log.progress(toward: goal, now: now)).current }
        #expect(try current(goal(.distance, km: 20)) == 5)
        #expect(try current(goal(.monthlyDistance, km: 80)) == 23)
        #expect(try current(goal(.yearlyDistance, km: 1_000)) == 44)
        #expect(try current(goal(.duration, seconds: 3_600)) == 1_800)
        #expect(try #require(log.progress(toward: goal(.distance, km: 5), now: now)).isMet)
        #expect(log.progress(toward: goal(.distance), now: now) == nil, "A goal without a target has no progress")
    }

    @Test("Pace weighs runs by distance and leaves out what is older than four weeks")
    func pace() throws {
        let log = RunLog([run(daysAgo: 1, km: 1, minutes: 10), run(daysAgo: 3, km: 9, minutes: 45), run(daysAgo: 60, km: 10, minutes: 30)],
                         calendar: calendar)
        let progress = try #require(log.progress(toward: goal(.pace, pace: 330), now: now))
        #expect(progress.current == 330 && progress.isMet)
        #expect(RunLog([run(daysAgo: 60, km: 10)], calendar: calendar).progress(toward: goal(.pace, pace: 330), now: now) == nil)
    }

    @Test("A race time from a run of another length is an estimate")
    func races() throws {
        let log = RunLog([run(daysAgo: 1, km: 5.02, minutes: 25), run(daysAgo: 2, km: 5.6, minutes: 27), run(daysAgo: 3, km: 12, minutes: 40)],
                         calendar: calendar)
        let fastest = try #require(log.best(.k5))
        #expect(fastest.run.km == 5.6 && fastest.seconds == 1_446 && fastest.isEstimate)
        let exact = RunLog([run(daysAgo: 1, km: 5.02, minutes: 25)], calendar: calendar).best(.k5)
        #expect(exact?.isEstimate == false && exact?.seconds == 1_494)
        #expect(log.best(.marathon) == nil)
        #expect(log.longest?.km == 12 && log.fastest?.km == 12 && log.longestTime?.km == 12)
    }

    @Test("Typed goals are read in the athlete's units and region")
    func typed() {
        #expect(RunGoalInput.distanceKm("10", unit: "km", locale: us) == 10)
        #expect(RunGoalInput.distanceKm("10", unit: "mi", locale: us) == 16.09344)
        #expect(RunGoalInput.distanceKm("7,5", unit: "km", locale: germany) == 7.5)
        #expect(RunGoalInput.distanceKm("0", unit: "km", locale: us) == nil)
        #expect(RunGoalInput.seconds(minutes: "90", locale: us) == 5_400)
        #expect(RunGoalInput.seconds(minutes: "1e99", locale: us) == nil)
        for bad in ["9", "9:75", "9:5", "0:30", ":30", "-1:30", "9:30:00", ""] {
            #expect(RunGoalInput.paceSecPerKm(bad, unit: "mi") == nil, "\(bad)")
        }
    }

    @Test("A saved pace comes back as it was typed", arguments: ["7:30", "8:00", "9:00", "10:00"])
    func paceReturns(typed: String) throws {
        #expect(try RunGoalInput.pace(#require(RunGoalInput.paceSecPerKm(typed, unit: "mi")), unit: "mi") == typed)
        #expect(try RunGoalInput.pace(#require(RunGoalInput.paceSecPerKm(typed, unit: "km")), unit: "km") == typed)
    }
}
