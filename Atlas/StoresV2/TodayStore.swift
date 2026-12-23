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

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore, journal: JournalStore, fuel: FuelStore, climbing: ClimbingStore, endurance: EnduranceStore) {
        self.context = context
        self.history = history
        self.recovery = recovery
        self.journal = journal
        self.fuel = fuel
        self.climbing = climbing
        self.endurance = endurance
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

    /// When to be asleep for the next wake time. Nil without a wake time or without enough nights.
    var bedtime: Date? {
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
        let calendar = context.calendar
        func today(_ date: Date) -> Bool { calendar.isDate(date, inSameDayAs: day) }
        var events: [DayTimelineStream.Event] = []
        if let night = recovery.nights.first(where: { calendar.isDate($0.day, inSameDayAs: day) }) {
            events.append(.init(id: "wake", kind: .wake, start: night.asleep.end, title: ""))
        }
        for workout in history.current.workouts where today(workout.startedAt) {
            let sport = history.current.facts.first { $0.id == workout.id }?.discipline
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
        let now = context.now(), calendar = context.calendar
        let recent = history.current.facts.filter { $0.date > context.daysAgo(42) }.map { (discipline: $0.discipline, start: $0.date) }
        var moment = QuickAction.Moment(now: now, disciplines: disciplines, isInSession: inSession, recent: recent)
        moment.lastMeal = fuel.meals.map(\.date).filter { $0 <= now }.max()
        moment.journaledToday = journal.journaled.contains(calendar.startOfDay(for: now))
        moment.weighedToday = fuel.weighings.contains { calendar.isDate($0.day, inSameDayAs: now) }
        moment.checklist = endurance.nextRace.flatMap { next in
            guard next.days <= 1 else { return nil }
            let list = endurance.checklist(for: next.race), stage = next.days == 0 ? RaceChecklist.Stage.raceMorning : .nightBefore
            let progress = list.progress(stage)
            return progress.done < progress.all ? list.id : nil
        }
        return QuickAction.suggest(moment, limit: limit, calendar: calendar)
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
        // The bedtime rests on the last nights, so only tonight's is known.
        if let bedtime { items.append(.init(id: "bedtime-\(context.day(bedtime).text)", topic: .bedtime, fireAt: bedtime.addingTimeInterval(-45 * 60), expiresAt: bedtime)) }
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
