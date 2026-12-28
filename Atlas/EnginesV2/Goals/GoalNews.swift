import Foundation

/// Something about a goal that is worth saying once.
struct GoalNews: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        /// The body reached the target, or the plan is over without it.
        case finished(isReached: Bool)
        /// The body answered in a week with a mark. This is the milestone.
        case mark(week: Int, GoalMark)
        /// Enough steps for this week.
        case weekReached(Int)
        /// The first step after a missed week or three idle days.
        case comeback
        /// This week can't be reached any more, and the next one repeats it.
        case weekLost(Int)
        /// Two weeks without a step. Atlas paused the goal and asks whether it goes on.
        case unused(since: Date)
    }

    /// The same news has the same ID on every phone.
    let id: String
    let goal: UUID
    let kind: Kind
    /// True for what deserves a celebration. Everything else is a short line of text.
    var isMilestone: Bool { switch kind { case .finished(let isReached): isReached; case .mark, .weekReached: true; default: false } }
}

extension GoalPlan {
    /// The most important first. A page shows one of them, and the store remembers which ones were seen.
    func news(on today: DayStamp, calendar: Calendar) -> [GoalNews] {
        func make(_ kind: GoalNews.Kind, _ name: String) -> GoalNews { GoalNews(id: "\(id.uuidString.lowercased())-\(name)", goal: id, kind: kind) }
        switch state {
        case .finished: return [make(.finished(isReached: weeks.last?.mark?.isReached == true), "finished")]
        case .stopped: return []
        case .paused(let since):
            // A break that the person or an illness asked for needs no question.
            guard let last = weeks.last(where: { $0.startsOn != nil }), last.result == .missed, last.done == 0 else { return [] }
            return [make(.unused(since: since), "unused-\(last.number)")]
        case .active: break
        }
        guard let current, let first = current.startsOn else { return [] }
        var news: [GoalNews] = []
        // The week before ends in the night, so its news belongs to the next morning.
        for week in weeks where week.startsOn != nil && week.number >= current.number - 1 {
            if let mark = week.mark, mark.isReached { news.append(make(.mark(week: week.number, mark), "mark-\(week.number)")) }
        }
        if current.done >= current.needed { news.append(make(.weekReached(current.number), "week-\(current.number)")) }
        if isComeback { news.append(make(.comeback, "comeback-\(today.text)")) }
        if current.isLost { news.append(make(.weekLost(current.number), "lost-\(current.number)-\(first.text)")) }
        return news
    }
}

extension Goal {
    /// The document with every week that can't change any more, and with its end. Nil when nothing is new.
    /// A week stays open for seven days after its last one, because people forget to log and devices send late.
    func closing(_ plan: GoalPlan, _ facts: GoalFacts) -> Goal? {
        guard end == nil else { return nil }
        var goal = self
        if case .finished(let date) = plan.state {
            goal.end = .finished(DayStamp(date, calendar: facts.calendar))
            goal.closed = plan.weeks
            goal.last = plan.now
            goal.leads = false
        } else {
            let over = plan.weeks.prefix { week in
                guard let first = week.startsOn, week.result != .running, week.result != .ahead else { return false }
                return facts.day(first, 14) <= facts.today
            }
            if over.count > closed.count { goal.closed = Array(over) }
        }
        return goal == self ? nil : goal
    }
}
