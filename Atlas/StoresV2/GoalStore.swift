import Foundation
import Observation

/// Goals with a week for every layer of their pentagon.
@MainActor @Observable
final class GoalStore {
    /// The leading goal first. They change only when something on them did.
    private(set) var plans: [GoalPlan] = []
    /// Goals that are over, newest first.
    private(set) var ended: [GoalPlan] = []
    /// What nobody has seen yet, the most important first. Show one at a time and call `seen`.
    private(set) var news: [GoalNews] = []
    /// The step of the leading goal by day, for the corner of the day pentagon.
    private(set) var corner: [DayStamp: DayShape.Input.Goal] = [:]

    @ObservationIgnored private var seenNews: [String]
    @ObservationIgnored private var facts: GoalFacts?
    @ObservationIgnored private let cache: DiskCache<[GoalPlan]>
    /// The plans of the last time, until the stores have read what they rest on.
    @ObservationIgnored private var last: [GoalPlan]
    @ObservationIgnored private var keeping: Task<Void, Never>?
    @ObservationIgnored private var shown: (plans: [GoalPlan], ended: [GoalPlan], news: [GoalNews], corner: [DayStamp: DayShape.Input.Goal]) = ([], [], [], [:])

    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore
    private let fuel: FuelStore
    private let strength: StrengthStore
    private let endurance: EnduranceStore
    private let preferences: PreferenceStore
    private let height: @MainActor () -> Double?

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore, fuel: FuelStore, strength: StrengthStore, endurance: EnduranceStore, preferences: PreferenceStore, height: @escaping @MainActor () -> Double?) {
        self.context = context
        self.history = history
        self.recovery = recovery
        self.fuel = fuel
        self.strength = strength
        self.endurance = endurance
        self.preferences = preferences
        self.height = height
        seenNews = context.setting("goalNews", [])
        cache = DiskCache("goals", context)
        last = context.records.list(.goal).isEmpty ? [] : cache.readNow()?.value ?? []
        follow()
    }

    var leading: GoalPlan? { plans.first }

    /// Every week of a running goal with its dates, its sessions and what the body should show. Nil until the store behind it has answered.
    func outline(_ id: UUID) -> GoalOutline? {
        guard let plan = plans.first(where: { $0.id == id }), let goal = goals.first(where: { $0.id == id }), isReady(plan.kind) else { return nil }
        return read([plan.kind]).outline(of: goal, plan)
    }

    // MARK: - A new goal

    /// Where the body is now, how far the slider goes and a first suggestion.
    func baseline(_ kind: GoalPlan.Kind) -> ViewState<GoalBaseline> {
        guard isReady(kind) else { return .loading }
        return read([kind]).baseline(kind)
    }

    /// The answer to a target, with the pentagon it would have. It works on the phone in well under a millisecond, so call it while the slider moves.
    func draft(_ kind: GoalPlan.Kind, target: Double, usual: Goal.Rhythm? = nil) -> GoalDraft {
        read([kind]).draft(kind, target: target, others: goals, usual: usual)
    }

    /// Starts a goal that Atlas plans. For weight this also sets the food target, and the page says so before.
    @discardableResult
    func start(_ draft: GoalDraft) -> Bool {
        guard draft.check.canStart, var goal = draft.goal, !goals.contains(where: { $0.id == goal.id }) else { return false }
        if let energy = draft.energy {
            goal.fedWeeks = [1]
            fuel.setTarget(kcal: energy.target, proteinG: fuel.saved?.dailyProteinTargetG ?? GoalFacts.protein(for: goal.start))
        }
        goal.leads = !goals.contains { $0.isActive && $0.leads }
        save(goal)
        preferences.change { $0.hidesGoal = false }
        update()
        return true
    }

    // MARK: - Every day

    /// Ticks off the step of today, or takes the tick back.
    func tick(_ step: GoalStep, isDone: Bool = true) {
        let day = context.day(step.day), id = Self.tickID(step.goal, day)
        if isDone { context.records.save(GoalTick(id: id, goal: step.goal, day: day), .goalDay, happenedAt: step.day) } else { context.records.remove(id, .goalDay) }
        Speed.begin(.save)
        update()
        if isDone { settled?(step.id) }
    }

    private static func tickID(_ goal: UUID, _ day: DayStamp) -> UUID { EnduranceStore.linked(goal, "day-\(day.text)") }

    /// A break until `resume`. Its days ask for nothing and miss nothing.
    func pause(_ id: UUID) {
        change(id) { goal in
            guard !goal.pauses.contains(where: { $0.to == nil }) else { return }
            goal.pauses.append(.init(from: context.day(context.now())))
        }
    }

    /// Ends a break, and also goes on with a goal that Atlas paused because nobody used it.
    func resume(_ id: UUID) {
        let today = context.day(context.now()), yesterday = context.day(context.daysAgo(1))
        change(id) { goal in
            goal.pauses = goal.pauses.compactMap { pause in
                guard pause.to == nil else { return pause }
                return pause.from < today ? .init(from: pause.from, to: yesterday) : nil
            }
            goal.resumed.append(today)
        }
    }

    /// Ends a goal before its time. It stays under `ended` with the weeks it had.
    func stop(_ id: UUID) {
        guard let plan = plans.first(where: { $0.id == id }) else { return }
        change(id) { goal in
            goal.end = .stopped(context.day(context.now()))
            goal.closed = plan.weeks.filter { $0.startsOn != nil }
            goal.last = plan.now
            goal.leads = false
        }
        passLead()
    }

    /// Takes a goal away for good. Ask first.
    func remove(_ id: UUID) {
        for tick in context.records.list(.goalDay) where tick.goal == id { context.records.remove(tick.id, .goalDay) }
        context.records.remove(id, .goal)
        passLead()
        update()
    }

    /// The goal that opens first and has the corner on Today.
    func lead(_ id: UUID) {
        for goal in goals where goal.isActive && goal.leads != (goal.id == id) { change(goal.id) { $0.leads = $0.id == id } }
    }

    func seen(_ item: GoalNews) {
        seenNews = Array((seenNews.filter { $0 != item.id } + [item.id]).suffix(200))
        context.set(seenNews, "goalNews")
        update()
        settled?(item.id)
    }

    // MARK: - Reminders

    /// Tonight's bedtime of a sleep goal that is running.
    var bedtime: Date? { plans.first { $0.kind == .sleep && $0.state == .active }?.todayStep?.time }

    /// The next steps that have a time, and the last milestone nobody has seen. The leading goal goes first on each day.
    func alerts(wakeMinutes: Int) -> [AlertPlan.Item] {
        guard let facts else { return [] }
        let calendar = context.calendar, now = context.now()
        var steps: [Date: AlertPlan.Item] = [:]
        for plan in plans {
            guard isReady(plan.kind), let goal = goals.first(where: { $0.id == plan.id }) else { continue }
            for item in facts.alerts(for: goal, plan) {
                let day = calendar.startOfDay(for: item.fireAt)
                if steps[day] == nil, item.fireAt > now { steps[day] = item }
            }
        }
        var items = steps.values.sorted { $0.fireAt < $1.fireAt }
        // Somebody with the app open sees it there. The alert is for the next morning, when they haven't.
        if let mark = news.first(where: \.isMilestone),
           let morning = calendar.nextDate(after: now, matching: DateComponents(hour: (wakeMinutes + 30) / 60 % 24, minute: (wakeMinutes + 30) % 60), matchingPolicy: .nextTime) {
            items.append(.init(id: mark.id, topic: .goalMark, fireAt: morning, expiresAt: morning.addingTimeInterval(12 * 3_600)))
        }
        return items
    }

    /// Runs when a planned alert has nothing left to say, with its ID.
    @ObservationIgnored var settled: ((String) -> Void)?

    // MARK: - Working it out

    /// Reads the clock again, keeps finished weeks and moves the food target of a new week.
    func refresh() {
        update()
        settleWeeks()
    }

    private func follow() {
        withObservationTracking { update() } onChange: { [weak self] in
            Task { @MainActor in self?.follow() }
        }
    }

    private var goals: [Goal] {
        let ticks = Dictionary(grouping: context.records.list(.goalDay), by: \.goal)
        return context.records.list(.goal).map { goal in
            var goal = goal
            goal.ticks = Set((ticks[goal.id] ?? []).map(\.day))
            return goal
        }
    }

    private func save(_ goal: Goal) { context.records.save(goal, .goal, happenedAt: goal.startedOn.date(calendar: context.calendar)) }

    private func change(_ id: UUID, _ edit: (inout Goal) -> Void) {
        guard let old = goals.first(where: { $0.id == id }) else { return }
        var goal = old
        edit(&goal)
        guard goal != old else { return }
        save(goal)
        update()
    }

    private func passLead() {
        let active = goals.filter(\.isActive)
        guard !active.contains(where: \.leads), let first = active.min(by: { ($0.startedOn, $0.id.uuidString) < ($1.startedOn, $1.id.uuidString) }) else { return }
        change(first.id) { $0.leads = true }
    }

    /// Whether the store behind a kind has answered. Before that a missing night would look like a missed one.
    private func isReady(_ kind: GoalPlan.Kind) -> Bool {
        switch kind {
        case .sleep: recovery.lastLoaded != nil
        case .weight: fuel.lastLoaded != nil
        case .run, .lift: history.lastLoaded != nil
        }
    }

    private func update() {
        let goals = goals
        guard !goals.isEmpty else { return show([], [], [:]) }
        let active = goals.filter(\.isActive)
        let facts = read(Set(active.map(\.kind)))
        self.facts = facts
        let plans = active.compactMap { goal in isReady(goal.kind) ? goal.plan(facts) : last.first { $0.id == goal.id } }
            .sorted { ($0.leads ? 0 : 1, $0.startedOn, $0.id.uuidString) < ($1.leads ? 0 : 1, $1.startedOn, $1.id.uuidString) }
        let ended = goals.filter { !$0.isActive }.map { $0.plan(facts) }.sorted { $0.endedOn > $1.endedOn }
        var corner: [DayStamp: DayShape.Input.Goal] = [:]
        if let first = plans.first, let goal = active.first(where: { $0.id == first.id }) { corner = facts.corner(of: goal, first) }
        show(plans, ended, corner)
    }

    private func show(_ plans: [GoalPlan], _ ended: [GoalPlan], _ corner: [DayStamp: DayShape.Input.Goal]) {
        let today = context.day(context.now()), calendar = context.calendar
        let news = (plans + ended).flatMap { $0.news(on: today, calendar: calendar) }.filter { !seenNews.contains($0.id) }.sorted { $0.rank < $1.rank }
        // Compared with copies, so that this store doesn't follow itself.
        if shown.plans != plans {
            shown.plans = plans
            self.plans = plans
            Speed.end(.save)
            if plans.allSatisfy({ isReady($0.kind) }) { keep(plans) }
        }
        if shown.ended != ended { shown.ended = ended; self.ended = ended }
        if shown.news != news { shown.news = news; self.news = news }
        if shown.corner != corner { shown.corner = corner; self.corner = corner }
    }

    private func keep(_ plans: [GoalPlan]) {
        last = plans
        let before = keeping, date = context.now()
        keeping = Task { [cache] in
            await before?.value
            await cache.write(plans, at: date)
        }
    }

    /// Weeks that can't change any more stay as they were, and a goal that is reached ends.
    private func settleWeeks() {
        guard let facts else { return }
        // Before version 2.0 (48) an evening goal waited for the next day, and a session from that day was lost.
        for goal in goals where goal.isActive && !goal.kind.isDaily && goal.startedOn > facts.today { change(goal.id) { $0.startedOn = facts.today } }
        for goal in goals where goal.isActive && isReady(goal.kind) {
            // A locked phone gives no nights, and that must not turn into missed weeks.
            if goal.kind == .sleep, recovery.nights.isEmpty, goal.ticks.isEmpty { continue }
            guard let plan = plans.first(where: { $0.id == goal.id }) else { continue }
            if let closed = goal.closing(plan, facts) { save(closed) }
            if let kcal = facts.newFoodTarget(for: goal, plan), let week = plan.current {
                change(goal.id) { $0.fedWeeks.append(week.number) }
                fuel.setTarget(kcal: kcal, proteinG: fuel.saved?.dailyProteinTargetG ?? GoalFacts.protein(for: goal.start))
            }
        }
        passLead()
        update()
    }

    /// Waits until the copy on this phone is written, for tests.
    func saved() async { await keeping?.value }

    private func read(_ kinds: Set<GoalPlan.Kind>) -> GoalFacts {
        let calendar = context.calendar, now = context.now()
        // The hours come from the device the person picked, and the times from whichever has them.
        var nights = Dictionary(recovery.nights.map { (calendar.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { _, last in last })
        for day in recovery.vitals[.sleepHours]?.days ?? [] {
            let date = calendar.startOfDay(for: day.day)
            nights[date] = Night(day: date, asleep: nights[date]?.asleep ?? DateInterval(start: date, duration: 0), hours: day.value)
        }
        let log = history.current
        var facts = GoalFacts(now: now, calendar: calendar, nights: Array(nights.values), weighings: fuel.weighings, intake: fuel.state.value ?? [], runs: log.runs, modes: recovery.modes)
        for case .lift(let exercise) in kinds {
            let muscle = log.movements[exercise]?.primary, week = now.addingTimeInterval(-8 * 86_400)
            facts.lifts[exercise] = .init(points: log.log.points[exercise] ?? [], needsDeload: strength.plateau(exercise)?.suggestsDeload ?? false,
                                          isBarbell: log.movements[exercise]?.equipment.contains(.barbell) ?? false, muscle: muscle,
                                          muscleDays: Set(log.sets.lazy.filter { $0.kind.isWorking && $0.date > week && log.movements[$0.exercise]?.primary == muscle }.map { facts.stamp($0.date) }))
        }
        if !facts.lifts.isEmpty { facts.firstLift = log.sets.map(\.date).min().map { DayStamp($0, calendar: calendar) } }
        let choice = preferences.current
        facts.targets = fuel.targets
        facts.target = fuel.target
        facts.tracksFood = choice.tracksFood
        if kinds.contains(.weight) { facts.expenditure = fuel.expenditure.value }
        if let floor = fuel.saved?.dailyCalorieFloor { facts.calorieFloor = floor }
        facts.heightCm = (height() ?? choice.heightCm).flatMap { (100...250).contains($0) ? $0 : nil }
        facts.age = endurance.limits.age ?? choice.lowestAge(at: now, calendar: calendar)
        facts.band = recovery.score.value?.band
        for sport in [Discipline.running, .lifting] { facts.usualStarts[sport] = log.facts.usualStart(sport, now: now, calendar: calendar) }
        facts.gym = strength.gym
        facts.unit = strength.unit
        return facts
    }
}

private extension GoalPlan {
    var endedOn: Date { switch state { case .finished(let date), .stopped(let date): date; default: startedOn } }
}

private extension GoalNews {
    var rank: Int { switch kind { case .finished: 0; case .mark: 1; case .weekReached: 2; case .comeback: 3; case .weekLost: 4; case .unused: 5 } }
}

extension GoalFacts {
    /// What the corner of the day pentagon shows for this goal: today, and the days of the last week that data can still change.
    func corner(of goal: Goal, _ plan: GoalPlan) -> [DayStamp: DayShape.Input.Goal] {
        var corner: [DayStamp: DayShape.Input.Goal] = [:]
        for week in plan.weeks {
            guard let first = week.startsOn, first <= today, day(first, 14) > today else { continue }
            if goal.kind.isDaily {
                for (index, slot) in week.slots.enumerated() where slot == .done || slot == .missed { corner[day(first, index)] = .steps(done: slot == .done ? 1 : 0, all: 1) }
            } else {
                for index in 0..<7 where day(first, index) < today && isTrained(day(first, index), for: goal) { corner[day(first, index)] = .steps(done: 1, all: 1) }
            }
        }
        // A break and a rest day are part of the plan, so the corner is full.
        let step = plan.todayStep
        corner[today] = step.map { $0.reason.isRest ? .steps(done: 0, all: 0) : .steps(done: $0.isDone && date(today) == $0.day ? 1 : 0, all: 1) } ?? .steps(done: 0, all: 0)
        return corner
    }
}
