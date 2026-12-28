import Foundation

extension Goal {
    /// The pentagon of the goal on this day. The same facts always give the same weeks, on every phone.
    func plan(_ facts: GoalFacts) -> GoalPlan {
        var plan = GoalPlan(id: id, kind: kind, startedOn: facts.date(startedOn), start: start, target: target, weeks: [], leads: leads)
        if let end {
            plan.weeks = closed
            plan.now = last
            plan.state = switch end { case .finished(let day): .finished(facts.date(day)); case .stopped(let day): .stopped(facts.date(day)) }
            return plan
        }

        let today = facts.today
        /// `stage` counts the weeks that moved the goal on. A missed week keeps it, so the next one asks for the same.
        var stage = 1, first = startedOn, empty = 0, extra = 0, isRepeat = false, done: [DayStamp] = []
        var next = 1, current: (week: GoalWeek, stage: Int)?
        while plan.weeks.count < 100 {
            next = stage
            let planned = first
            // Days off between two weeks add no layer.
            while first <= today, facts.isOff(first, for: self) { first = facts.day(first, 1) }
            if first > today {
                if planned <= today { plan.state = .paused(since: facts.date(facts.offSince(today, for: self))) }
                break
            }
            let number = plan.weeks.count + 1
            var week: GoalWeek
            if closed.count >= number {
                week = closed[number - 1]
                first = week.startsOn ?? first
            } else {
                let found = facts.week(number, stage: stage, from: first, of: self)
                week = found.week
                week.isRepeat = isRepeat
                done += found.done
            }
            let end = facts.day(first, 7)
            plan.weeks.append(week)
            if end > today {
                next = stage + 1
                current = (week, stage)
                if facts.isOff(today, for: self) { plan.state = .paused(since: facts.date(facts.offSince(today, for: self))) }
                break
            }

            switch week.result {
            case .missed:
                isRepeat = true
                empty = week.done == 0 ? empty + 1 : 0
                guard empty == 2 else { break }
                // Two weeks without a single step. Atlas stops counting and asks, so a forgotten goal doesn't grow for months.
                empty = 0
                guard let back = resumed.filter({ $0 >= end }).min() else {
                    plan.state = .paused(since: facts.date(end))
                    return plan.adding(ahead(from: stage, after: plan.weeks.count))
                }
                first = back
                continue
            case .paused:
                (isRepeat, empty) = (false, 0)
            case .reached, .running, .ahead:
                (isRepeat, empty) = (false, 0)
                if stage < length { stage += 1 } else if week.result != .reached {
                    // The last night isn't known yet.
                    return plan.with(now: facts.latest(self))
                } else if week.mark?.isReached == true || extra == Self.extraWeeks {
                    plan.state = .finished(facts.date(facts.day(end, -1)))
                    return plan.with(now: week.measured ?? facts.latest(self))
                } else { extra += 1 }
            }
            first = end
        }

        plan.now = facts.latest(self)
        // Weight, a run and a lift can arrive before the plan does. Sleep has to hold until the end.
        if plan.state == .active, kind != .sleep, let now = plan.now, isMet(by: now), !plan.weeks.isEmpty, kind != .weight || facts.days(from: startedOn, to: today) >= 7 {
            plan.weeks[plan.weeks.count - 1].mark = GoalMark(expected: kind.rounded(target), measured: now, isLowerBetter: isLowerBetter)
            plan.weeks[plan.weeks.count - 1].measured = now
            plan.weeks[plan.weeks.count - 1].result = .reached
            plan.state = .finished(facts.date(today))
            return plan
        }
        plan = plan.adding(ahead(from: next, after: plan.weeks.count))
        if plan.state == .active, let current {
            plan.todayStep = facts.step(of: self, stage: current.stage, in: current.week)
            plan.nextWeek = facts.preview(of: self, stage: current.week.isLost ? current.stage : current.stage + 1)
            plan.isComeback = facts.isComeback(of: self, plan.weeks, done: done)
        }
        return plan
    }

    private func ahead(from stage: Int, after count: Int) -> [GoalWeek] {
        guard stage <= length else { return [] }
        return (stage...length).enumerated().map { index, stage in
            GoalWeek(number: count + index + 1, slots: Array(repeating: .ahead, count: places), needed: needed, mark: mark(stage))
        }
    }

    var places: Int { kind.isDaily ? 7 : sessions }
    /// Spare days are part of every plan. Two lifting sessions have their spare time in the seven days they can fall on.
    var needed: Int { kind.isDaily ? 5 : 2 }

    func mark(_ stage: Int) -> GoalMark? { isMark(stage) ? GoalMark(expected: expected(stage), isLowerBetter: isLowerBetter) : nil }
}

private extension GoalPlan {
    func adding(_ ahead: [GoalWeek]) -> GoalPlan {
        var plan = self
        plan.weeks += ahead
        return plan
    }

    func with(now: Double?) -> GoalPlan {
        var plan = self
        plan.now = now
        return plan
    }
}

extension GoalFacts {
    /// One week from its first day, with the days that had their step.
    func week(_ number: Int, stage: Int, from first: DayStamp, of goal: Goal) -> (week: GoalWeek, done: [DayStamp]) {
        let days = (0..<7).map { day(first, $0) }, isOver = days[6] < today
        let off = Set(days.filter { isOff($0, for: goal) })
        var slots: [GoalWeek.Slot], done: [DayStamp]
        if goal.kind.isDaily {
            slots = days.map { off.contains($0) ? .paused : slot(on: $0, goal, stage: stage) }
            done = zip(days, slots).filter { $1 == .done }.map(\.0)
        } else {
            done = days.filter { $0 <= today && isTrained($0, for: goal) }
            let count = min(done.count, goal.sessions)
            let paused = min(goal.sessions - count, Int((Double(off.count * goal.sessions) / 7).rounded()))
            let left = days.filter { $0 >= today && !off.contains($0) && !done.contains($0) }.count
            let ahead = min(goal.sessions - count - paused, left)
            slots = Array(repeating: .done, count: count) + Array(repeating: .missed, count: goal.sessions - count - paused - ahead)
                + Array(repeating: .ahead, count: ahead) + Array(repeating: .paused, count: paused)
        }

        let paused = slots.filter { $0 == .paused }.count, open = slots.count - paused
        let needed = paused == 0 ? goal.needed : min(goal.needed, Int((Double(goal.needed * open) / Double(slots.count)).rounded(.up)))
        var week = GoalWeek(number: number, slots: slots, needed: needed, mark: goal.mark(stage), result: .running, startsOn: first)
        // A mean over half a week jumps around, so nights and weight speak when the week is over. A run or a lift counts at once.
        if !goal.kind.isDaily || isOver, !slots.contains(.ahead) || !goal.kind.isDaily {
            week.measured = measured(goal, from: first, through: min(days[6], today))
            week.mark?.measured = week.measured
        }
        guard isOver else { return (week, done) }
        week.result = paused * 2 > slots.count ? .paused : week.done >= needed || week.mark?.isReached == true ? .reached : week.isLost ? .missed : .running
        // The mark moves on with the repeated week.
        if week.result == .missed || week.result == .paused, week.mark?.isReached != true { week.mark = nil }
        return (week, done)
    }

    /// Whether the step of an evening or a day was done.
    private func slot(on day: DayStamp, _ goal: Goal, stage: Int) -> GoalWeek.Slot {
        let isTicked = goal.ticks.contains(day)
        if goal.kind == .sleep {
            guard let night = nights[day] else {
                // A device can send the night late in the morning.
                return isTicked ? .done : day < today && (self.day(day, 1) < today || calendar.component(.hour, from: now) >= 12) ? .missed : .ahead
            }
            // The body got its sleep, whenever that was.
            let hours = goal.kind.rounded(goal.start + (goal.target - goal.start) * (goal.rhythm.map { Double(goal.shift(stage)) / Double(max($0.shift, 1)) } ?? 1))
            if night.hours >= hours { return .done }
            guard night.asleep.duration > 0, let bed = goal.bed(stage) else { return isTicked ? .done : .missed }
            // A quarter of an hour to fall asleep, and ten minutes of patience.
            return night.asleep.start <= time(bed + 25, on: day) ? .done : .missed
        }
        guard tracksFood, let target = targets.on(day, current: target)?.target, target.kcal > 0 else {
            let hasFood = tracksFood && food[day].map { $0.isComplete != false && $0.kcal > 0 } ?? false
            return weights[day] != nil || hasFood ? .done : day < today ? .missed : .ahead
        }
        // Far too little isn't a good day either, and a day that was only half logged says nothing.
        let range = goal.isLowerBetter ? 0.8...1.05 : 0.95...1.15
        if let eaten = food[day], eaten.isComplete != false, range.contains(eaten.kcal / Double(target.kcal)) { return .done }
        return day < today ? .missed : .ahead
    }

    /// A run or this lift on that day, or a tick for one that nobody logged.
    func isTrained(_ day: DayStamp, for goal: Goal) -> Bool {
        if goal.ticks.contains(day) { return true }
        if case .lift(let exercise) = goal.kind { return lifts[exercise]?.points.contains { stamp($0.date) == day } ?? false }
        return runDays.contains(day)
    }

    /// The value for "now", over the last seven days since the start.
    func latest(_ goal: Goal) -> Double? {
        measured(goal, from: max(goal.startedOn, day(today, goal.kind == .sleep ? -7 : -6)), through: today, least: goal.kind == .weight ? 4 : nil)
    }

    func offSince(_ last: DayStamp, for goal: Goal) -> DayStamp {
        var first = last
        for _ in 0..<366 {
            let before = day(first, -1)
            guard before >= goal.startedOn, isOff(before, for: goal) else { break }
            first = before
        }
        return first
    }

    /// The first finished step after a missed week or after three days without one.
    func isComeback(of goal: Goal, _ weeks: [GoalWeek], done: [DayStamp]) -> Bool {
        // The step of last night is known in the morning.
        let known = goal.kind == .sleep ? [today, day(today, -1)] : [today]
        guard let latest = known.first(where: done.contains) else { return false }
        guard let before = done.filter({ $0 < latest }).max() else {
            // Nothing in the last weeks. The first step of a new goal is a start and no comeback.
            return goal.closed.contains { $0.done > 0 } || days(from: goal.startedOn, to: latest) > 7
        }
        let idle = (1..<max(1, days(from: before, to: latest))).filter { !isOff(day(before, $0), for: goal) }.count
        guard let week = weeks.last(where: { $0.startsOn != nil }), let start = week.startsOn else { return idle >= 3 }
        return idle >= 3 || (before < start && latest >= start && week.isRepeat)
    }
}
