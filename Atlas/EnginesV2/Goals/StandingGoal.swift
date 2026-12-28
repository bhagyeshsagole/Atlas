import Foundation

/// A target without weeks, as earlier versions of Atlas saved it. It counts on by itself until somebody changes or removes it.
struct StandingGoal: Equatable, Identifiable, Sendable {
    enum Kind: Codable, Hashable, Sendable {
        /// Workouts of one kind from Monday to Sunday.
        case sessions(WorkoutTrackType)
        /// Kilometers in this week, month or year.
        case distance(TrainingPeriod.Length)
        /// Seconds of running this week.
        case runTime
        /// Seconds for a kilometer, as the mean of the last 28 days.
        case pace
        /// Kilograms on the bar.
        case lift(exercise: UUID, reps: Int)
    }

    /// What a new goal sheet starts with when the person wants weeks for this target.
    struct Plan: Equatable, Sendable { let kind: GoalPlan.Kind, target: Double }

    let id: UUID
    let kind: Kind
    /// In the unit of the kind.
    let target: Double
    /// Nil when nothing was logged that counts.
    var current: Double?
    /// From 0 to 1, counted like on the older pages.
    var fraction: Double?
    /// Nil for what Atlas has no recipe for, such as a distance in a year.
    var plan: Plan?
    /// A goal with weeks for the same thing is running, so a list can leave this one out.
    var isPlanned = false
    var isMet: Bool { (fraction ?? 0) >= 1 }
}

extension RunGoal {
    /// Nil without a usable number.
    func standing(_ log: RunLog, now: Date) -> StandingGoal? {
        let (kind, target): (StandingGoal.Kind, Double?) = switch type {
        case .distance: (.distance(.week), targetDistanceKm)
        case .monthlyDistance: (.distance(.month), targetDistanceKm)
        case .yearlyDistance: (.distance(.year), targetDistanceKm)
        case .duration: (.runTime, targetDurationSeconds.map(Double.init))
        case .pace: (.pace, targetPaceSecPerKm.map(Double.init))
        }
        guard let target, target > 0 else { return nil }
        let progress = log.progress(toward: self, now: now)
        var goal = StandingGoal(id: id, kind: kind, target: target, current: progress?.current, fraction: progress?.fraction)
        // Only a pace over a known distance is a time that a plan can aim for.
        if type == .pace, paceBasis == .distance, let km = paceBasisValue, (1.5...50).contains(km) { goal.plan = .init(kind: .run(meters: km * 1_000), target: (target * km).rounded()) }
        return goal
    }
}

extension RunLog {
    /// The runs of the training log, also those without a distance, because their time counts.
    init(_ history: History, calendar: Calendar) {
        let measured = Dictionary(history.runs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.init(history.workouts.filter { $0.workoutType == "run" }.map { workout in
            let run = measured[workout.id]
            return Run(id: workout.id, start: workout.startedAt, seconds: workout.seconds.map { Int($0) }, km: run.map { $0.meters / 1_000 },
                       paceSecPerKm: run.map { Int(($0.seconds / $0.meters * 1_000).rounded()) }, subtype: workout.workoutSubtype)
        }, calendar: calendar)
    }
}
