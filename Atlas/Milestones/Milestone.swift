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

    /// Accent for the badge, derived from the kind so it reads as one of the
    /// three achievement families. Uses existing Theme tokens.
    var tint: Color {
        switch kind {
        case .workoutCount: return Theme.accentLifting          // green
        case .prCount:      return Theme.readinessYellow        // gold
        case .streakWeeks:  return Color(hex: "FF9F0A")         // streak orange (matches StreakDetailSheet)
        }
    }
}

// MARK: - Catalog

extension Milestone {

    static let workoutMilestones: [Milestone] = [
        Milestone(id: "workouts-1",   kind: .workoutCount, threshold: 1,   title: "First Rep",         subtitle: "You logged your first workout.",       iconName: "figure.strengthtraining.traditional"),
        Milestone(id: "workouts-10",  kind: .workoutCount, threshold: 10,  title: "Getting Going",     subtitle: "10 workouts in the books.",            iconName: "flame.fill"),
        Milestone(id: "workouts-25",  kind: .workoutCount, threshold: 25,  title: "Building Momentum", subtitle: "25 workouts logged.",                  iconName: "bolt.fill"),
        Milestone(id: "workouts-50",  kind: .workoutCount, threshold: 50,  title: "Halfway to 100",    subtitle: "50 workouts and counting.",            iconName: "dumbbell.fill"),
        Milestone(id: "workouts-100", kind: .workoutCount, threshold: 100, title: "Century",           subtitle: "100 workouts. Serious consistency.",   iconName: "100.circle.fill"),
        Milestone(id: "workouts-250", kind: .workoutCount, threshold: 250, title: "Iron Habit",        subtitle: "250 workouts logged.",                 iconName: "trophy.fill"),
        Milestone(id: "workouts-500", kind: .workoutCount, threshold: 500, title: "Unbreakable",       subtitle: "500 workouts. Elite dedication.",      iconName: "crown.fill"),
    ]

    static let prMilestones: [Milestone] = [
        Milestone(id: "pr-1",   kind: .prCount, threshold: 1,   title: "First PR",        subtitle: "Your first personal record.",       iconName: "trophy.fill"),
        Milestone(id: "pr-10",  kind: .prCount, threshold: 10,  title: "Record Breaker",  subtitle: "10 personal records set.",          iconName: "medal.fill"),
        Milestone(id: "pr-25",  kind: .prCount, threshold: 25,  title: "Relentless",      subtitle: "25 PRs and still climbing.",        iconName: "star.fill"),
        Milestone(id: "pr-50",  kind: .prCount, threshold: 50,  title: "PR Machine",      subtitle: "50 personal records.",              iconName: "flame.fill"),
        Milestone(id: "pr-100", kind: .prCount, threshold: 100, title: "Century of PRs",  subtitle: "100 personal records. Incredible.", iconName: "crown.fill"),
    ]

    static let streakMilestones: [Milestone] = [
        Milestone(id: "streak-4",  kind: .streakWeeks, threshold: 4,  title: "One Month Strong",  subtitle: "4 weeks without missing.",         iconName: "flame.fill"),
        Milestone(id: "streak-12", kind: .streakWeeks, threshold: 12, title: "Quarter Locked In", subtitle: "12-week training streak.",         iconName: "calendar"),
        Milestone(id: "streak-26", kind: .streakWeeks, threshold: 26, title: "Half-Year Habit",   subtitle: "26 weeks of consistency.",         iconName: "checkmark.seal.fill"),
        Milestone(id: "streak-52", kind: .streakWeeks, threshold: 52, title: "A Full Year",       subtitle: "52 weeks of showing up.",          iconName: "crown.fill"),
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
