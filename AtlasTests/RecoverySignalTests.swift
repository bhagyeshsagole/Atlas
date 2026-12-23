import Foundation
import Testing
@testable import Atlas

@Suite("F-244…F-251 recovery")
struct RecoverySignalTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }()

    private func time(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test("A day without any recovery value has no readiness")
    func unknown() {
        let empty = HealthMetrics.fixture(restingHeartRate: nil, hrvMS: nil, sleepHours: nil, sleepQuality: nil, readinessScore: .adequate)
        #expect(empty.readiness == nil)
        #expect(empty.signals(averages: (60, 55)).map(\.standing) == [.missing, .missing, .missing])
        let slept = HealthMetrics.fixture(restingHeartRate: nil, hrvMS: nil, sleepHours: 8, readinessScore: .optimal)
        #expect(slept.readiness == .optimal)
    }

    @Test("Each reason compares with the average behind the score")
    func signals() {
        let day = HealthMetrics.fixture(restingHeartRate: 60, hrvMS: 50, sleepHours: 6)
        let signals = day.signals(averages: (hrv: 60, rhr: 55))
        #expect(signals.map(\.kind) == [.sleep, .hrv, .restingHeartRate])
        // 17% below the average, and 9% above it.
        #expect(signals.map(\.standing) == [.fair, .poor, .poor])
        #expect(day.signals(averages: (nil, nil)).map(\.standing) == [.fair, .noAverage, .noAverage])
        #expect(day.signals(averages: (50, 60)).map(\.standing) == [.fair, .good, .good])
        #expect(day.signals(averages: (55, 58)).map(\.standing) == [.fair, .fair, .fair])
    }

    @Test("Sleep limits", arguments: [(7.0, RecoverySignal.Standing.good), (6.9, .fair), (5.5, .fair), (5.4, .poor)])
    func sleep(hours: Double, standing: RecoverySignal.Standing) {
        #expect(RecoverySignal(kind: .sleep, value: hours, average: nil).standing == standing)
    }

    @Test("A morning takes the median from the evening before until 11:00")
    func mornings() {
        let days = DateInterval(start: time(20, 0), end: time(22, 0))
        let found = HealthBridge.mornings([
            (time(19, 17, 59), 500), (time(19, 18), 40), (time(20, 3), 60), (time(20, 10, 59), 80), (time(20, 11), 500),
            (time(20, 23), 30), (time(21, 5), 50), (time(21, 6), 0), (time(21, 20), 500)
        ], in: days, calendar: calendar)
        #expect(found.map(\.date) == [time(20, 0), time(21, 0)], "The evening of the last day belongs to the next period")
        #expect(found.map(\.value) == [60, 40])
    }

    @Test("An average needs a value")
    func average() {
        #expect(RecoveryTrend.average([]) == nil)
        #expect(RecoveryTrend.average([(time(20, 0), 6), (time(21, 0), 8)]) == 7)
    }

    @Test("Only steps and energy add up over a day")
    func totals() {
        #expect(HealthMetricKind.allCases.filter(\.isTotal) == [.steps, .activeEnergy])
    }
}
