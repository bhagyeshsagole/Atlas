import Foundation
import HealthKit
import OSLog
import Supabase

/// What more than one page needs.
extension ProgressViewModel {
    // MARK: - Internal Helpers

    func workoutsForCategory(_ category: ProgressCategory, weekOffset: Int) -> [ProgressWorkout] {
        let weekStart = weekStartForOffset(weekOffset)
        let weekEnd = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart

        return workouts.filter { workout in
            isWorkout(workout, in: category) && workout.startedAt >= weekStart && workout.startedAt < weekEnd
        }
    }

    func weekVolume(for category: ProgressCategory, weekOffset: Int) -> Double {
        let weekWorkouts = workoutsForCategory(category, weekOffset: weekOffset)

        if category == .running {
            let distance = weekWorkouts.reduce(0.0) { partial, workout in
                partial + (runStats(for: workout.id)?.distanceKm ?? 0)
            }
            return distance > 0 ? distance : Double(weekWorkouts.count)
        }

        let ids = Set(weekWorkouts.map(\.id))
        let relevantSets = sets.filter { ids.contains($0.workout_id) }
        let volume = relevantSets.reduce(0.0) { partial, set in
            guard let weight = volumeWeightLb(for: set), let reps = set.reps else { return partial }
            return partial + (weight * Double(reps))
        }
        return volume > 0 ? volume : Double(relevantSets.count)
    }

    func exerciseTrend(from weightedSets: [(set: ProgressSetRow, weightLb: Double)]) -> ProgressTrend {
        guard !weightedSets.isEmpty else { return .maintaining }

        var weeklyMax: [Date: Double] = [:]
        for item in weightedSets {
            guard let d = workoutDate(forWorkoutId: item.set.workout_id) else { continue }
            let ws = startOfWeek(for: d)
            weeklyMax[ws] = max(weeklyMax[ws] ?? 0, item.weightLb)
        }

        let weeks = weeklyMax.keys.sorted()
        guard weeks.count >= 2 else { return .maintaining }

        let half = max(1, weeks.count / 2)
        let firstWeeks = weeks.prefix(half)
        let lastWeeks = weeks.suffix(half)

        let firstAvg = firstWeeks.reduce(0.0) { $0 + (weeklyMax[$1] ?? 0) } / Double(firstWeeks.count)
        let lastAvg = lastWeeks.reduce(0.0) { $0 + (weeklyMax[$1] ?? 0) } / Double(lastWeeks.count)

        if firstAvg <= 0 { return .maintaining }
        let ratio = (lastAvg - firstAvg) / firstAvg
        if ratio > 0.03 { return .improving }
        if ratio < -0.03 { return .declining }
        return .maintaining
    }

    func isWorkout(_ workout: ProgressWorkout, in category: ProgressCategory) -> Bool {
        switch category {
        case .running:
            return workout.workoutType == "run"
        case .weightTraining:
            return workout.workoutType == "lift"
        }
    }

    func workoutDate(forWorkoutId workoutId: UUID) -> Date? {
        atlasWorkoutDates[workoutId] ?? workouts.first(where: { $0.id == workoutId })?.startedAt
    }

    func weightLb(for set: ProgressSetRow) -> Double? {
        if let lb = set.weight_lb { return lb }
        if let kg = set.weight_kg { return WeightConversion.lb(fromKg: kg) }
        return nil
    }

    func volumeWeightLb(for set: ProgressSetRow) -> Double? {
        guard let base = weightLb(for: set) else { return nil }
        return (set.is_each_hand ?? false) ? (base * 2.0) : base
    }

    func weekStartForOffset(_ offset: Int) -> Date {
        let base = startOfWeek(for: Date())
        return calendar.date(byAdding: .day, value: offset * 7, to: base) ?? base
    }

    func startOfWeek(for date: Date) -> Date {
        var cal = calendar
        cal.firstWeekday = 2 // Monday
        let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return cal.date(from: comps) ?? cal.startOfDay(for: date)
    }

    static func parseISO(_ value: String) -> Date? {
        Timestamp.date(value)
    }

    static func dateString(_ date: Date) -> String {
        DateFormatter.cached("yyyy-MM-dd", timeZone: .current).string(from: date)
    }
}

extension Date {
    func startOfMonth(using calendar: Calendar = .current) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: self)
        return calendar.date(from: comps) ?? self
    }

    func endOfMonth(using calendar: Calendar = .current) -> Date {
        let start = startOfMonth(using: calendar)
        let next = calendar.date(byAdding: DateComponents(month: 1, day: 0), to: start) ?? start
        return calendar.date(byAdding: .second, value: -1, to: next) ?? next
    }
}
