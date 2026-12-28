import SwiftUI

// MARK: - Milestone
//
// A one-time achievement unlocked when a cumulative value crosses a threshold.
// Atlas celebrates three sources (see skillupdates.md T17): total workouts,
// cumulative personal records, and the week-based training streak. Streaks are
// week-based in Atlas (`consecutiveWorkoutWeekStreak`), so thresholds are weeks,
// not days.

enum MilestoneKind: String, Codable, Sendable {
    case workoutCount
    case prCount
    case streakWeeks
}

struct Milestone: Identifiable, Codable, Sendable, Hashable {
    let id: String
    let kind: MilestoneKind
    let threshold: Int
    let title: String
    let subtitle: String
    let iconName: String

}

// MARK: - Catalog

extension Milestone {

    static let workoutMilestones: [Milestone] = [
        Milestone(id: "workouts-1", kind: .workoutCount, threshold: 1, title: "First workout", subtitle: "This is where your log starts.", iconName: "dumbbell"),
        Milestone(id: "workouts-10", kind: .workoutCount, threshold: 10, title: "10 workouts", subtitle: "Each pentagon is one you logged.", iconName: "dumbbell"),
        Milestone(id: "workouts-25", kind: .workoutCount, threshold: 25, title: "25 workouts", subtitle: "Each dot is one you logged.", iconName: "dumbbell"),
        Milestone(id: "workouts-50", kind: .workoutCount, threshold: 50, title: "50 workouts", subtitle: "Each dot is one you logged.", iconName: "dumbbell"),
        Milestone(id: "workouts-100", kind: .workoutCount, threshold: 100, title: "100 workouts", subtitle: "Each dot is one you logged.", iconName: "trophy"),
        Milestone(id: "workouts-250", kind: .workoutCount, threshold: 250, title: "250 workouts", subtitle: "Each dot is one you logged.", iconName: "trophy"),
        Milestone(id: "workouts-500", kind: .workoutCount, threshold: 500, title: "500 workouts", subtitle: "Each dot is one you logged.", iconName: "trophy"),
    ]

    static let prMilestones: [Milestone] = [
        Milestone(id: "pr-1", kind: .prCount, threshold: 1, title: "First record", subtitle: "Your heaviest set so far on one exercise.", iconName: "medal"),
        Milestone(id: "pr-10", kind: .prCount, threshold: 10, title: "10 records", subtitle: "Each pentagon is a set that beat your best.", iconName: "medal"),
        Milestone(id: "pr-25", kind: .prCount, threshold: 25, title: "25 records", subtitle: "Each dot is a set that beat your best.", iconName: "medal"),
        Milestone(id: "pr-50", kind: .prCount, threshold: 50, title: "50 records", subtitle: "Each dot is a set that beat your best.", iconName: "medal"),
        Milestone(id: "pr-100", kind: .prCount, threshold: 100, title: "100 records", subtitle: "Each dot is a set that beat your best.", iconName: "medal"),
    ]

    static let streakMilestones: [Milestone] = [
        Milestone(id: "streak-4", kind: .streakWeeks, threshold: 4, title: "4 weeks in a row", subtitle: "You trained in every one of them.", iconName: "calendar"),
        Milestone(id: "streak-12", kind: .streakWeeks, threshold: 12, title: "12 weeks in a row", subtitle: "You trained in every one of them.", iconName: "calendar"),
        Milestone(id: "streak-26", kind: .streakWeeks, threshold: 26, title: "Half a year in a row", subtitle: "You trained in every one of these weeks.", iconName: "calendar"),
        Milestone(id: "streak-52", kind: .streakWeeks, threshold: 52, title: "A full year", subtitle: "You trained in every one of these weeks.", iconName: "calendar"),
    ]

    static let catalog: [Milestone] = workoutMilestones + prMilestones + streakMilestones
}

// MARK: - Pure evaluation (unit-testable, no state)

enum MilestoneEvaluator {

    /// Milestones in `catalog` at or below `value` that are not already unlocked.
    static func newlyUnlocked(
        catalog: [Milestone],
        value: Int,
        alreadyUnlocked: Set<String>
    ) -> [Milestone] {
        catalog.filter { $0.threshold <= value && !alreadyUnlocked.contains($0.id) }
    }

    /// The single milestone worth celebrating when several cross at once: the
    /// highest threshold reached.
    static func mostSignificant(_ milestones: [Milestone]) -> Milestone? {
        milestones.max { $0.threshold < $1.threshold }
    }
}
