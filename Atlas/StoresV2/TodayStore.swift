import Foundation
import Observation

/// One day in order, what to do next and which reminders go out.
@MainActor @Observable
final class TodayStore {
    private(set) var disciplines: ActiveDisciplines
    /// The time the athlete wants to get up, in minutes after midnight. Nil turns the bedtime off.
    var wakeMinutes: Int? { didSet { context.set(wakeMinutes, "wakeMinutes") } }
    private(set) var off: Set<AlertPlan.Topic>

    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore
    private let journal: JournalStore
    private let fuel: FuelStore
    private let climbing: ClimbingStore
    private let endurance: EnduranceStore
    private let goals: GoalStore

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore, journal: JournalStore, fuel: FuelStore, climbing: ClimbingStore, endurance: EnduranceStore, goals: GoalStore) {
        self.context = context
        self.history = history
        self.recovery = recovery
        self.journal = journal
        self.fuel = fuel
        self.climbing = climbing
        self.endurance = endurance
        self.goals = goals
        disciplines = .saved(for: context.account, in: context.defaults)
        wakeMinutes = context.setting("wakeMinutes", nil)
        // Atlas already sends a morning check-in, so the brief takes its place only when the athlete turns it on.
        off = context.setting("alertsOff", [.morningBrief, .loadChange, .weeklyDigest, .retest, .projectReset])
    }

    // MARK: - Sports

    /// Hides a sport from Home and quick actions. Its history stays.
    func set(_ discipline: Discipline, on: Bool) {
        disciplines.set(discipline, on: on)
        disciplines.save(for: context.account, in: context.defaults)
    }

    // MARK: - The day

    /// When to be asleep for the next wake time. A sleep goal decides it while it runs, so the app names one time for an evening.
    /// Nil without a goal, a wake time or enough nights.
    var bedtime: Date? {
        if let planned = goals.bedtime { return planned }
        guard let wakeMinutes else { return nil }
        let now = context.now()
        let next = context.calendar.nextDate(after: now, matching: DateComponents(hour: wakeMinutes / 60, minute: wakeMinutes % 60), matchingPolicy: .nextTime)
        return next.flatMap { recovery.bedtime(wakingAt: $0) }
    }

    func phase(inSession: Bool = false, sunrise: Date? = nil, sunset: Date? = nil) -> DayPhase {
        DayPhase.at(context.now(), inSession: inSession, bedtime: bedtime, sunrise: sunrise, sunset: sunset, calendar: context.calendar)
    }

    /// Names of events come from what the athlete logged. The interface adds words for the rest, by kind.
    func timeline(on day: Date) -> DayTimelineStream {
        let calendar = context.calendar, start = calendar.startOfDay(for: day), end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        // Two comparisons for each entry. Asking the calendar takes a thousand times longer.
        func today(_ date: Date) -> Bool { date >= start && date < end }
        var events: [DayTimelineStream.Event] = []
        if let night = recovery.nights.first(where: { calendar.isDate($0.day, inSameDayAs: day) }) {
            events.append(.init(id: "wake", kind: .wake, start: night.asleep.end, title: ""))
        }
        let log = history.current
        // The newest come last, so an ordinary day is found after a few steps.
        let sessions = log.workouts[log.workouts.partitioningIndex { $0.startedAt >= start }...].prefix { $0.startedAt < end }
        for workout in sessions {
            let sport = log.facts.last { $0.id == workout.id }?.discipline
            let isClimb = sport == .bouldering || sport == .ropeClimbing
            events.append(.init(id: "workout-\(workout.id)", kind: isClimb ? .climb : .workout, start: workout.startedAt, end: workout.seconds.map { workout.startedAt.addingTimeInterval($0) },
                                title: workout.title ?? "", discipline: sport, record: workout.id))
        }
        for meal in fuel.meals where today(meal.date) { events.append(.init(id: "meal-\(meal.id)", kind: .meal, start: meal.date, title: meal.name, record: meal.id)) }
        for drink in fuel.drinks where today(drink.date) {
            let kind: DayTimelineStream.Event.Kind = drink.kind == .water ? .water : drink.kind == .caffeine ? .caffeine : .supplement
            events.append(.init(id: "intake-\(drink.id)", kind: kind, start: drink.date, title: drink.name ?? "", record: drink.id))
        }
        for hang in climbing.hangSessions where today(hang.date) { events.append(.init(id: "hang-\(hang.id)", kind: .hangboard, start: hang.date, title: hang.plan.name, discipline: .bouldering, record: hang.id)) }
        if let bedtime, today(bedtime) { events.append(.init(id: "bedtime", kind: .bedtime, start: bedtime, title: "")) }
        for race in endurance.races where today(race.day) { events.append(.init(id: "race-\(race.id)", kind: .planned, start: race.day, title: race.name, record: race.id)) }
        return DayTimelineStream(day: day, events: events, calendar: calendar)
    }

    func quickActions(inSession: Bool = false, limit: Int = 4) -> [QuickAction] {
        QuickAction.suggest(moment(inSession: inSession), limit: limit, calendar: context.calendar)
    }

    /// Every sport that can be started, the likeliest first. Both kinds of climbing share one screen.
    var sports: [Discipline] {
        let (known, others) = QuickAction.sports(moment(inSession: false), calendar: context.calendar)
        var seen: Set<URL> = []
        return (known + others).filter { sport in QuickAction.start(sport).url.map { seen.insert($0).inserted } ?? false }
    }

    /// The race list that is due today or tomorrow and isn't finished.
    var openChecklist: UUID? { moment(inSession: false).checklist }

    private func moment(inSession: Bool) -> QuickAction.Moment {
        let now = context.now(), calendar = context.calendar
        let facts = history.current.facts, since = context.daysAgo(42)
        let recent = facts[facts.partitioningIndex { $0.date > since }...].map { (discipline: $0.discipline, start: $0.date) }
        var moment = QuickAction.Moment(now: now, disciplines: disciplines, isInSession: inSession, recent: recent)
        moment.lastMeal = fuel.meals.map(\.date).filter { $0 <= now }.max()
        moment.journaledToday = journal.journaled.contains(calendar.startOfDay(for: now))
        moment.weighedToday = fuel.weighings.last.map { calendar.isDate($0.day, inSameDayAs: now) } ?? false
        moment.checklist = endurance.nextRace.flatMap { next in
            guard next.days <= 1 else { return nil }
            let list = endurance.checklist(for: next.race), stage = next.days == 0 ? RaceChecklist.Stage.raceMorning : .nightBefore
            let progress = list.progress(stage)
            return progress.done < progress.all ? list.id : nil
        }
        return moment
    }

    // MARK: - Reminders

    func set(_ topic: AlertPlan.Topic, on: Bool) {
        if on { off.remove(topic) } else { off.insert(topic) }
        context.set(off, "alertsOff")
    }

    /// Everything the features would like to say in the next days. `AlertPlan` picks a few.
    func proposals() -> [AlertPlan.Item] {
        let now = context.now(), calendar = context.calendar
        var items: [AlertPlan.Item] = []
        func at(_ hour: Int, _ minute: Int = 0, on day: Date) -> Date { calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day }
        for offset in 0..<3 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: now)) else { continue }
            let stamp = context.day(day).text, wake = wakeMinutes ?? 7 * 60 + 30
            let brief = at(wake / 60, wake % 60, on: day).addingTimeInterval(15 * 60)
            items.append(.init(id: "brief-\(stamp)", topic: .morningBrief, fireAt: brief, expiresAt: brief.addingTimeInterval(4 * 3_600)))
        }
        let goal = goals.alerts(wakeMinutes: wakeMinutes ?? 7 * 60 + 30)
        items += goal
        // The bedtime rests on the last nights, so only tonight's is known. The step of a sleep goal says the same.
        if let bedtime, off.contains(.goalStep) || goals.bedtime == nil { items.append(.init(id: "bedtime-\(context.day(bedtime).text)", topic: .bedtime, fireAt: bedtime.addingTimeInterval(-45 * 60), expiresAt: bedtime)) }
        if let next = endurance.nextRace, next.race.priority != .c {
            for days in [14, 7, 1] where next.days >= days {
                guard let day = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: next.race.day)) else { continue }
                items.append(.init(id: "race-\(next.race.id)-\(days)", topic: .raceCountdown, fireAt: at(18, on: day), expiresAt: next.race.day))
            }
        }
        for item in climbing.projects {
            guard let left = item.progress.daysLeft, left <= 7, let resets = item.project.resetsOn, let day = calendar.date(byAdding: .day, value: -2, to: resets) else { continue }
            items.append(.init(id: "reset-\(item.project.id)-\(context.day(resets).text)", topic: .projectReset, fireAt: at(17, on: max(day, now)), expiresAt: resets))
        }
        if let test = endurance.swimTests.last { items.append(.init(id: "retest-\(test.id)", topic: .retest, fireAt: at(18, on: test.retest(calendar: calendar)))) }
        if let trend = history.load.value, trend.change == .muchHigher { items.append(.init(id: "load-\(context.day(now).text)", topic: .loadChange, fireAt: at(18, on: now))) }
        return items
    }

    /// The reminders to schedule. `delivered` comes from the notification center.
    func alerts(delivered: [(topic: AlertPlan.Topic, id: String, date: Date)], silent: QuietHours?, inSession: Bool = false) -> AlertPlan {
        let calendar = context.calendar
        return AlertPlan.make(proposals(), delivered: delivered, off: off, now: context.now(), inSession: inSession, calendar: calendar) { date in
            guard let silent, silent.contains(date, calendar: calendar) else { return nil }
            return calendar.nextDate(after: date, matching: DateComponents(hour: silent.end / 60, minute: silent.end % 60), matchingPolicy: .nextTime)
        }
    }

    /// Reads a typed or spoken line. It gives a draft that the athlete confirms, and never saves by itself.
    func read(_ text: String, unit: MassUnit, usesMiles: Bool) -> LogDraft? { LogDraft(text, unit: unit, usesMiles: usesMiles, now: context.now()) }
}
