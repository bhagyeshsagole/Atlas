import Foundation
import Testing
@testable import Atlas

@Suite("Readiness scoring")
struct ReadinessScoringTests {
    @Test("no recovery signals falls back to adequate")
    func noSignalsAreAdequate() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: nil, rhr: nil, sleepHours: nil, avgHRV: nil, avgRHR: nil
        ) == .adequate)
    }

    @Test("very short sleep forces recovery")
    func poorSleepForcesRecovery() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 90, rhr: 45, sleepHours: 4.9, avgHRV: 60, avgRHR: 55
        ) == .recovery)
    }

    @Test("all signals clearly above baseline produce peak")
    func strongSignalsProducePeak() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 70, rhr: 50, sleepHours: 8.5, avgHRV: 60, avgRHR: 55
        ) == .peak)
    }

    @Test("solid baseline signals produce optimal")
    func baselineSignalsProduceOptimal() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 60, rhr: 55, sleepHours: 7.5, avgHRV: 60, avgRHR: 55
        ) == .optimal)
    }

    @Test("mixed midrange signals produce adequate")
    func mixedSignalsProduceAdequate() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 55, rhr: 56, sleepHours: 7.5, avgHRV: 60, avgRHR: 55
        ) == .adequate)
    }

    @Test("weak signals produce fatigued")
    func weakSignalsProduceFatigued() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 40, rhr: 55, sleepHours: 8, avgHRV: 60, avgRHR: 55
        ) == .fatigued)
    }

    @Test("suppressed HRV plus elevated RHR forces recovery")
    func combinedStressForcesRecovery() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 40, rhr: 65, sleepHours: 7.5, avgHRV: 60, avgRHR: 55
        ) == .recovery)
    }

    @Test("low sleep plus elevated RHR forces recovery")
    func lowSleepAndElevatedRHRForceRecovery() {
        #expect(HealthMetrics.ReadinessScore.compute(
            hrv: 60, rhr: 65, sleepHours: 5.2, avgHRV: 60, avgRHR: 55
        ) == .recovery)
    }

    @Test("simple scoring without baselines can still produce peak")
    func simpleScoringProducesPeak() {
        #expect(HealthMetrics.ReadinessScore.computeSimple(
            hrv: 70, rhr: 50, sleepHours: 8.5
        ) == .peak)
    }
}

@Suite("Workout week streak")
struct WorkoutWeekStreakTests {
    private let calendar = TestFactory.utcCalendar
    private let reference = TestFactory.date(year: 2026, month: 7, day: 15)

    private func workout(daysFromReference days: Int) -> ProgressWorkout {
        let date = calendar.date(byAdding: .day, value: days, to: reference) ?? reference
        return .fixture(startedAt: date)
    }

    private func streak(_ workouts: [ProgressWorkout]) -> Int {
        ProgressViewModel.consecutiveWorkoutWeekStreak(
            workouts: workouts,
            referenceDate: reference,
            calendar: calendar
        )
    }

    @Test("empty history has zero streak")
    func emptyHistory() {
        #expect(streak([]) == 0)
    }

    @Test("one workout in current week has one-week streak")
    func currentWeekOnly() {
        #expect(streak([workout(daysFromReference: 0)]) == 1)
    }

    @Test("workouts in current and previous weeks make two-week streak")
    func consecutiveTwoWeeks() {
        #expect(streak([
            workout(daysFromReference: 0),
            workout(daysFromReference: -7)
        ]) == 2)
    }

    @Test("multiple workouts in one week count once")
    func multipleWorkoutsCountOnce() {
        #expect(streak([
            workout(daysFromReference: 0),
            workout(daysFromReference: 2),
            workout(daysFromReference: -7)
        ]) == 2)
    }

    @Test("a missing previous week breaks an older chain")
    func gapBreaksChain() {
        #expect(streak([
            workout(daysFromReference: 0),
            workout(daysFromReference: -14)
        ]) == 1)
    }

    @Test("previous-week activity without current-week activity is zero")
    func currentWeekIsRequired() {
        #expect(streak([workout(daysFromReference: -7)]) == 0)
    }

    @Test("next Monday is excluded from current week")
    func nextWeekBoundaryIsExcluded() {
        let nextMonday = TestFactory.date(year: 2026, month: 7, day: 20)
        #expect(streak([.fixture(startedAt: nextMonday)]) == 0)
    }
}

@Suite("Automatic meal type")
struct AutomaticMealTypeTests {
    private let calendar = TestFactory.utcCalendar

    private func mealType(hour: Int) -> String {
        LogMealIntent.mealType(
            for: TestFactory.date(year: 2026, month: 1, day: 1, hour: hour),
            calendar: calendar
        )
    }

    @Test("midnight is breakfast")
    func midnight() { #expect(mealType(hour: 0) == "breakfast") }

    @Test("ten is breakfast")
    func breakfastUpperBoundary() { #expect(mealType(hour: 10) == "breakfast") }

    @Test("eleven starts lunch")
    func lunchLowerBoundary() { #expect(mealType(hour: 11) == "lunch") }

    @Test("fourteen is lunch")
    func lunchUpperBoundary() { #expect(mealType(hour: 14) == "lunch") }

    @Test("fifteen starts dinner")
    func dinnerLowerBoundary() { #expect(mealType(hour: 15) == "dinner") }

    @Test("twenty is dinner")
    func dinnerUpperBoundary() { #expect(mealType(hour: 20) == "dinner") }

    @Test("twenty-one starts snack")
    func snackLowerBoundary() { #expect(mealType(hour: 21) == "snack") }

    @Test("twenty-three is snack")
    func endOfDaySnack() { #expect(mealType(hour: 23) == "snack") }
}
