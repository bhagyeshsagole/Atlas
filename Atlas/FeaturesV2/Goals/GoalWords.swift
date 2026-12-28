import Foundation

/// The words of goals. The engines give kinds and numbers only.
@MainActor
enum GoalWords {
    private static var usesMiles: Bool { UserPreferences.shared.distanceUnit == "mi" }

    static func distance(_ meters: Double) -> String {
        let value = usesMiles ? Units.miles(km: meters / 1_000) : meters / 1_000
        if !usesMiles, meters < 1_000 { return "\(Words.whole(meters)) m" }
        if abs(meters - 42_195) < 60 { return "marathon" }
        if abs(meters - 21_097.5) < 60 { return "half marathon" }
        return Words.tenth(value) + (usesMiles ? " mi" : " km")
    }

    /// A measured distance. A marathon that ran a little long keeps its number.
    static func length(_ meters: Double) -> String {
        (usesMiles ? Units.miles(km: meters / 1_000) : meters / 1_000).formatted(.number.precision(.fractionLength(0...2))) + (usesMiles ? " mi" : " km")
    }

    /// Height gained, in feet for people who use miles.
    static func climb(_ meters: Double) -> String { usesMiles ? "\(Words.whole(Units.feet(meters: meters))) ft" : "\(Words.whole(meters)) m" }

    static func pace(_ secondsPerKm: Double) -> String { Units.clock(usesMiles ? Units.pacePerMile(perKm: secondsPerKm) : secondsPerKm) + (usesMiles ? " a mile" : " a kilometer") }

    static func mass(_ kg: Double, _ stores: AthleteStores) -> String { "\(Words.tenth(stores.strength.unit.from(kg: kg))) \(stores.strength.unit.rawValue)" }

    /// Weight on a bar. Half pounds and tenths of a pound don't exist there.
    static func load(_ kg: Double, _ stores: AthleteStores) -> String {
        let unit = stores.strength.unit, value = unit.from(kg: kg)
        return "\(unit == .lb ? Words.whole(value) : Words.tenth((value * 2).rounded() / 2)) \(unit.rawValue)"
    }

    static func lift(_ id: UUID, _ stores: AthleteStores) -> String { stores.history.current.exercises[id]?.name ?? "Lift" }

    static func amount(_ value: Double, _ kind: GoalPlan.Kind, _ stores: AthleteStores) -> String {
        switch kind {
        case .sleep: Words.hours(value)
        case .weight: mass(value, stores)
        case .lift: load(value, stores)
        case .run: Units.clock(value)
        }
    }

    static func name(_ plan: GoalPlan, _ stores: AthleteStores) -> String { name(plan.kind, plan.target, stores) }

    static func name(_ kind: GoalPlan.Kind, _ target: Double, _ stores: AthleteStores) -> String {
        switch kind {
        case .sleep: "Sleep \(Words.spokenHours(target))"
        case .weight: "Weigh \(mass(target, stores))"
        case .run(let meters): "Run \(distance(meters)) in \(Units.clock(target))"
        case .lift(let id): "\(lift(id, stores)) \(load(target, stores))"
        }
    }

    /// What one week counts.
    static func unit(_ kind: GoalPlan.Kind, _ count: Int) -> String {
        switch kind {
        case .sleep: count == 1 ? "night" : "nights"
        case .weight: count == 1 ? "day" : "days"
        case .run: count == 1 ? "run" : "runs"
        case .lift: count == 1 ? "session" : "sessions"
        }
    }

    private static func spelled(_ number: Int) -> String {
        let words = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven"]
        return words.indices.contains(number) ? words[number] : "\(number)"
    }

    /// The one sentence under the pentagon of a goal.
    static func sentence(_ plan: GoalPlan, _ stores: AthleteStores) -> String {
        switch plan.state {
        case .finished: return plan.weeks.last?.mark?.isReached == true ? "You reached it." : "The plan is over. You are at \(plan.now.map { amount($0, plan.kind, stores) } ?? "an unknown value") now."
        case .stopped: return "You ended this goal early."
        case .paused(let since): return "Paused since \(since.formatted(.dateTime.month().day())). Paused days don’t count as missed."
        case .active: break
        }
        guard let week = plan.current else { return "The first week starts tomorrow." }
        if week.isLost { return "This week won’t make it. The next one repeats it, so nothing is lost." }
        if week.toGo == 0 { return "This week is done." }
        let more = "\(spelled(week.toGo)) more \(unit(plan.kind, week.toGo)) this week"
        return week.spare == 0 ? "\(more), none to spare." : "\(more), \(spelled(week.spare).lowercased()) to spare."
    }

    static func place(_ plan: GoalPlan) -> String {
        switch plan.state {
        case .finished: "Finished"
        case .stopped: "Ended early"
        case .paused: "Paused"
        case .active: plan.current.map { "Week \($0.number) of \(plan.weeks.count)" } ?? "\(plan.weeks.count) weeks"
        }
    }

    // MARK: - Today's step

    static func headline(_ step: GoalStep, plan: GoalPlan, stores: AthleteStores) -> String {
        if case .rest = step.reason { return "Rest today" }
        switch step.picture {
        case .night(let night): return "In bed by \(step.time.map(Words.time) ?? Words.clock(night.bed))"
        case .energyGap(let energy): return "Eat about \(Words.whole(Double(energy.target))) kcal"
        case .weighIns: return "Step on the scale"
        case .intervals(let parts): return session(parts, reason: step.reason)
        case .sets(let sets):
            let working = sets.filter { !$0.isWarmup }
            guard let first = working.first else { return "Warm up only" }
            return "\(working.count) × \(first.reps) at \(mass(first.kg, stores))"
        }
    }

    private static func session(_ parts: [StepPicture.Segment], reason: GoalStep.Reason) -> String {
        let fast = parts.filter { $0.effort == .hard || $0.effort == .steady }
        if case .test = reason, let meters = fast.compactMap(\.meters).max() { return "Run \(distance(meters)) as fast as you can" }
        if let first = fast.first {
            let size = first.meters.map(distance) ?? Words.minutes(first.seconds / 60)
            return fast.count > 1 ? "\(fast.count) × \(size) fast" : "\(size) at a steady effort"
        }
        let meters = parts.compactMap(\.meters).reduce(0, +)
        return meters > 0 ? "Easy run, \(distance(meters))" : "Easy run, \(Words.minutes(parts.map(\.seconds).reduce(0, +) / 60))"
    }

    static func reason(_ step: GoalStep, plan: GoalPlan, stores: AthleteStores) -> String {
        switch step.reason {
        case .earlierThanUsual(let minutes):
            if case .night(let night) = step.picture { return "\(Words.minutes(minutes)) earlier than usual. Turn the lights low at \(Words.clock(night.lightsLow))." }
            return "\(Words.minutes(minutes)) earlier than usual."
        case .keepWakeTime:
            if case .night(let night) = step.picture { return "Get up at \(Words.clock(night.wake)), also on days off." }
            return "Get up at the same time, also on days off."
        case .energyGap(let kcal): return kcal >= 0 ? "About \(kcal) kcal less than you use." : "About \(-kcal) kcal more than you use."
        case .weighIn: return "Atlas first learns how much energy you use. Weigh in and log your meals."
        case .hardSession: return "The fast session of this week."
        case .easySession: return "Slow enough to talk."
        case .longSession: return "The longest run of this week. Keep it slow."
        case .workingWeight: return "This week’s working weight."
        case .test: return "This session shows what changed."
        case .rest: return "Rest days belong to the plan."
        }
    }

    /// What VoiceOver says about the picture of a step.
    static func spoken(_ picture: StepPicture, stores: AthleteStores) -> String {
        switch picture {
        case .night(let night):
            "Lights low at \(Words.clock(night.lightsLow)), in bed at \(Words.clock(night.bed)), up at \(Words.clock(night.wake))." + (night.usualBed.map { " You usually go to bed at \(Words.clock($0))." } ?? "")
        case .energyGap(let energy): "You use about \(energy.burned) kilocalories a day. The plan is \(energy.target), and you ate \(energy.eaten ?? 0) today."
        case .weighIns(let days): "\(days.compactMap(\.self).count) weigh-ins in the last seven days."
        case .intervals(let parts): parts.map { "\($0.effort.rawValue) \($0.meters.map(distance) ?? Words.minutes(max(1, $0.seconds / 60)))" }.joined(separator: ", ")
        case .sets(let sets): sets.map { "\($0.reps) reps at \(mass($0.kg, stores))" + ($0.isWarmup ? " to warm up" : "") }.joined(separator: ", ")
        }
    }

    // MARK: - A single week

    static func week(_ week: GoalWeek, _ plan: GoalPlan, _ stores: AthleteStores) -> String {
        let done = "\(week.done) of \(week.needed) \(unit(plan.kind, week.needed))"
        let measured = week.measured.map { " Measured: \(amount($0, plan.kind, stores))." } ?? ""
        if let mark = week.mark {
            let expected = amount(mark.expected, plan.kind, stores)
            if mark.isReached { return "Your body reached \(expected) in this week.\(measured)" }
            if week.result == .ahead || week.result == .running { return "A mark. Your body should show \(expected) here.\(week.result == .running ? " \(done) so far." : "")" }
            return "The mark was \(expected).\(measured)"
        }
        return switch week.result {
        case .ahead: "\(week.needed) of \(week.slots.count) \(unit(plan.kind, week.slots.count)) make this week."
        case .running: "\(done) so far.\(measured)"
        case .reached: "\(done), done.\(measured)"
        case .missed: "\(done). The week after repeated it.\(measured)"
        case .paused: "You had a break in this week."
        }
    }

    static func proof(_ plan: GoalPlan, _ stores: AthleteStores) -> String {
        guard let now = plan.now else { return "Atlas shows a result after the first measurements." }
        let change = now - plan.start, isBetter = plan.target < plan.start ? change < 0 : change > 0
        let size = switch plan.kind {
        case .sleep: Words.minutes(Int((abs(change) * 60).rounded()))
        case .weight, .lift: mass(abs(change), stores)
        case .run: Units.clock(abs(change))
        }
        guard abs(change) > 0.01, isBetter else { return "No clear change since the start yet." }
        return switch plan.kind {
        case .sleep: "You sleep \(size) longer than at the start."
        case .weight: "Your trend is \(size) \(change < 0 ? "lower" : "higher") than at the start."
        case .run: "You are \(size) faster than at the start."
        case .lift: "You lift \(size) more than at the start."
        }
    }

    static func next(_ picture: StepPicture, plan: GoalPlan, stores: AthleteStores) -> String {
        switch picture {
        case .night(let night): "In bed by \(Words.clock(night.bed))"
        case .energyGap(let energy): "About \(energy.target) kcal a day"
        case .weighIns: "Weigh in most mornings"
        case .intervals(let parts): session(parts, reason: .hardSession)
        case .sets(let sets): sets.first { !$0.isWarmup }.map { "\(sets.filter { !$0.isWarmup }.count) × \($0.reps) at \(mass($0.kg, stores))" } ?? "Warm-up sets"
        }
    }

    // MARK: - News

    static func title(_ news: GoalNews, _ plan: GoalPlan, _ stores: AthleteStores) -> String {
        switch news.kind {
        case .finished(let isReached): isReached ? "You reached your goal" : "The plan is over"
        case .mark(_, let mark): mark.measured.map { "\(amount($0, plan.kind, stores)) measured" } ?? "Mark reached"
        case .weekReached(let number): "Week \(number) is done"
        case .comeback: "Good to have you back"
        case .weekLost: "This week won’t make it"
        case .unused: "Still working on this?"
        }
    }

    static func detail(_ news: GoalNews, _ plan: GoalPlan, _ stores: AthleteStores) -> String {
        switch news.kind {
        case .finished(let isReached):
            isReached ? "From \(amount(plan.start, plan.kind, stores)) to \(amount(plan.now ?? plan.target, plan.kind, stores)) in \(plan.weeks.count) weeks."
                : "You went from \(amount(plan.start, plan.kind, stores)) to \(amount(plan.now ?? plan.start, plan.kind, stores)). Set a closer goal to go on."
        case .mark(let week, let mark): "The mark of week \(week) was \(amount(mark.expected, plan.kind, stores)). Your body got there."
        case .weekReached: "Every \(unit(plan.kind, 1)) you add this week is extra."
        case .comeback: "The step after a pause counts like any other."
        case .weekLost: "The next one repeats it, so nothing is lost."
        case .unused(let since): "Atlas paused this goal on \(since.formatted(.dateTime.month().day())), because nothing happened for two weeks."
        }
    }
}
