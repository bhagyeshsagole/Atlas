import Foundation

extension GoalFacts {
    /// What a goal would like to say in the next days. `AlertPlan` lets one goal alert through on a day.
    /// Sleep has a time for every evening of this week. A session has the hour the person usually trains at, and only today, because the next step depends on this one.
    func alerts(for goal: Goal, _ plan: GoalPlan) -> [AlertPlan.Item] {
        guard plan.state == .active, let week = plan.current, let first = week.startsOn, let step = plan.todayStep else { return [] }
        func item(_ day: DayStamp, from start: Date, to end: Date) -> AlertPlan.Item { .init(id: "\(goal.id.uuidString.lowercased())-\(day.text)", topic: .goalStep, fireAt: start, expiresAt: end) }
        if case .night(let night) = step.picture {
            // The clock of the picture starts again at midnight, and the evening goes on.
            let bed = night.bed < 1_080 ? night.bed + 1_440 : night.bed
            return (0..<3).compactMap { offset in
                let evening = day(DayStamp(step.day, calendar: calendar), offset)
                guard evening < day(first, 7), offset > 0 || !step.isDone else { return nil }
                return item(evening, from: time(bed - Goal.windDown, on: evening), to: time(bed, on: evening))
            }
        }
        guard !goal.kind.isDaily, !step.isDone, step.reason != .rest, let usualStart = usualStarts[goal.kind.discipline] else { return [] }
        let start = time(usualStart, on: today)
        return [item(today, from: start.addingTimeInterval(-3_600), to: start.addingTimeInterval(3_600))]
    }
}

extension GoalPlan.Kind {
    var discipline: Discipline { if case .run = self { .running } else { .lifting } }
}

extension [SessionFacts] {
    /// The usual start of a sport in minutes after midnight, from the last six weeks. Nil below three sessions, or when they are spread over the day.
    func usualStart(_ discipline: Discipline, now: Date, calendar: Calendar) -> Int? {
        let starts = filter { $0.discipline == discipline && $0.date <= now && now.timeIntervalSince($0.date) < 42 * 86_400 }
            .map { calendar.component(.hour, from: $0.date) * 60 + calendar.component(.minute, from: $0.date) }.sorted()
        guard starts.count >= 3 else { return nil }
        let middle = starts[starts.count / 2]
        return starts.filter { abs($0 - middle) <= 120 }.count * 3 >= starts.count * 2 ? middle : nil
    }
}
