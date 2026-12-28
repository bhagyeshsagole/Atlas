import Foundation

/// The whole plan in words and numbers, to read before a goal starts and while it runs.
/// Weeks that are ahead say what the plan expects by then. Atlas works out their exact weights and paces when they begin.
struct GoalOutline: Equatable, Sendable {
    struct Session: Equatable, Identifiable, Sendable {
        /// From 1, inside its week.
        let number: Int
        /// The day it was done, or the day that suits it best. Only in the week that runs now.
        var day: Date?
        let reason: GoalStep.Reason
        let picture: StepPicture
        var isDone = false
        var id: Int { number }
    }

    struct Week: Equatable, Identifiable, Sendable {
        let number: Int
        let from: Date
        let to: Date
        let result: GoalWeek.Result
        /// Empty for a weight goal, where the food target decides, and for weeks that are over.
        let sessions: [Session]
        /// What the body should show when the week ends.
        let expected: Double
        let isMark: Bool
        var id: Int { number }
    }

    let from: Date
    /// The last day when no week is missed.
    let to: Date
    let weeks: [Week]

    var current: Week? { weeks.first { $0.result == .running } }
    /// The next week that asks the body for an answer.
    var nextMark: Week? { weeks.first { $0.isMark && ($0.result == .running || $0.result == .ahead) } }
}

extension GoalFacts {
    func outline(of goal: Goal, _ plan: GoalPlan) -> GoalOutline {
        let ahead = plan.weeks.filter { $0.startsOn == nil }.count
        var first = goal.startedOn, weeks: [GoalOutline.Week] = []
        for (index, week) in plan.weeks.enumerated() {
            first = week.startsOn ?? first
            // Weeks ahead count back from the goal. The week that runs comes right before them.
            let left = plan.weeks.count - index - 1, stage = max(1, goal.length - left), isOver = week.startsOn != nil && week.result != .running
            let distance = max(0, index - (plan.weeks.count - ahead) + 1)
            var sessions: [GoalOutline.Session] = []
            if !isOver { sessions = self.sessions(of: goal, stage: stage, ahead: distance) }
            if week.result == .running, !goal.kind.isDaily {
                for (place, found) in sessionDays(of: goal, from: first).enumerated() where sessions.indices.contains(place) { (sessions[place].day, sessions[place].isDone) = (found.day.map(date), found.isDone) }
            }
            weeks.append(.init(number: week.number, from: date(first), to: date(day(first, 6)), result: week.result, sessions: sessions,
                               expected: week.mark?.expected ?? goal.expected(stage), isMark: week.mark != nil))
            first = day(first, 7)
        }
        return GoalOutline(from: date(goal.startedOn), to: weeks.last?.to ?? date(goal.startedOn), weeks: weeks)
    }

    private func sessions(of goal: Goal, stage: Int, ahead: Int) -> [GoalOutline.Session] {
        switch goal.kind {
        case .sleep: preview(of: goal, stage: stage).map { [.init(number: 1, reason: .earlierThanUsual(minutes: goal.shift(stage)), picture: $0)] } ?? []
        case .weight: []
        case .run(let meters):
            (0..<goal.sessions).map { number in
                let found = run(goal, meters, stage, session: number, ahead: ahead)
                return .init(number: number + 1, reason: found.reason, picture: found.picture)
            }
        case .lift(let exercise):
            (0..<goal.sessions).map { number in
                let found = lift(goal, exercise, stage, session: number, ahead: ahead)
                return .init(number: number + 1, reason: found.reason, picture: found.picture)
            }
        }
    }

    /// The days of the week that runs now: those that had a session, then the best ones for what is left. Nil when the week has no room for one.
    func sessionDays(of goal: Goal, from first: DayStamp) -> [(day: DayStamp?, isDone: Bool)] {
        let days = (0..<7).map { day(first, $0) }, done = days.filter { $0 <= today && isTrained($0, for: goal) }, open = days.filter { !isOff($0, for: goal) && $0 >= today }
        let planned = goal.sessions == 3 ? [0, 2, 4] : [0, 3]
        // A muscle that worked today with another lift, or a day that asks for rest, takes today away.
        let isFree = band != .rest && !(goal.kind.exercise.flatMap { lifts[$0]?.muscleDays.contains(today) } ?? false)
        var last = done.last
        return (0..<goal.sessions).map { index in
            if done.indices.contains(index) { return (done[index], true) }
            let earliest = max(isFree ? today : day(today, 1), day(first, planned[min(index, planned.count - 1)]), last.map { day($0, 2) } ?? first)
            // A full week has no room for a day between, so the last days are taken as they come.
            guard let found = open.first(where: { $0 >= earliest }) ?? open.last(where: { day in last.map { day > $0 } ?? true }) else { return (nil, false) }
            last = found
            return (found, false)
        }
    }
}

extension GoalPlan.Kind {
    var exercise: UUID? { if case .lift(let id) = self { id } else { nil } }
}
