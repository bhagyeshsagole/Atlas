import Foundation
import Observation

/// Every day as a pentagon. Today is worked out at once after each entry, and the days before it away from the screen.
@MainActor @Observable
final class DayStore {
    /// Finished values for the screen. They change only when something on them did.
    private(set) var today = ViewState<DayShape>.loading
    private(set) var body = ViewState<BodyResponse>.loading
    /// What is known about each day, today included.
    var known: [DayFacts] { facts.values.filter { $0.day != shown?.facts.day } + [shown?.facts].compactMap(\.self) }
    /// Changes when a day before today did, so an open month draws again.
    private(set) var revision = 0
    /// Months that are being read right now, by their first day.
    private(set) var loading: Set<Date> = []
    /// The share of a running session, from 0 to 1. Nil without one.
    var sessionProgress: Double?

    /// The food store keeps this many days, so newer days never need a request.
    static let window = 60

    private struct Saved: Codable, Sendable { var facts: [DayFacts] = [], months: [String: Date] = [:] }
    private struct Shown: Codable, Sendable { var facts: DayFacts, shape: DayShape }

    @ObservationIgnored private var facts: [DayStamp: DayFacts] = [:]
    /// When the older months were read, by their first day.
    @ObservationIgnored private var monthsRead: [String: Date] = [:]
    @ObservationIgnored private var months: [Date: MonthShapes] = [:]
    @ObservationIgnored private var sessions: [Date: [Date]] = [:]
    @ObservationIgnored private var sessionsRevision = -1
    @ObservationIgnored private var sessionsCalendar: Calendar?
    @ObservationIgnored private var shown: Shown?
    @ObservationIgnored private var lastToday: ViewState<DayShape>?
    @ObservationIgnored private var lastBody: ViewState<BodyResponse>?
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var older: Set<UUID> = []
    @ObservationIgnored private var catchingUp: Task<Void, Never>?
    /// What the days before today were last worked out from.
    @ObservationIgnored private var past: DaySources?

    @ObservationIgnored private let cache: DiskCache<Saved>
    @ObservationIgnored private let first: DiskCache<Shown>
    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore
    private let fuel: FuelStore
    private let suggestions: TodayStore
    private let goals: GoalStore
    private let preferences: PreferenceStore
    private let weeklyTarget: @MainActor () -> Int

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore, fuel: FuelStore, today: TodayStore, goals: GoalStore, preferences: PreferenceStore, weeklyTarget: @escaping @MainActor () -> Int) {
        self.context = context
        self.history = history
        self.recovery = recovery
        self.fuel = fuel
        suggestions = today
        self.goals = goals
        self.preferences = preferences
        self.weeklyTarget = weeklyTarget
        cache = DiskCache("days", context)
        first = DiskCache("today", context)
        // One small file, read at once, so the first frame already has the day.
        if let saved = first.readNow(), saved.value.facts.day == context.day(context.now()) {
            shown = saved.value
            facts[saved.value.facts.day] = saved.value.facts
            show(.stale(saved.value.shape, lastUpdated: saved.date), saved.value.facts.body.map { .stale($0, lastUpdated: saved.date) } ?? .loading)
        }
        follow()
    }

    // MARK: - Reading

    /// The shape of a day. Nil when Atlas knows nothing about it, or hasn't read its month yet.
    func shape(on day: Date) -> DayShape? {
        _ = revision
        if context.calendar.isDate(day, inSameDayAs: context.now()) { return today.value }
        let date = context.calendar.startOfDay(for: day)
        return facts[context.day(day)].map { DayShape($0.input(at: date, sessions: counts, calendar: context.calendar)) }
    }

    /// What the body showed on a day. Past days can't be changed.
    func body(on day: Date) -> BodyResponse? {
        _ = revision
        return context.calendar.isDate(day, inSameDayAs: context.now()) ? body.value : facts[context.day(day)]?.body
    }

    /// A month from this phone, without waiting. Call `load(month:)` when it says that older days are missing.
    func month(_ date: Date) -> MonthShapes {
        _ = revision
        let calendar = context.calendar
        guard let span = calendar.dateInterval(of: .month, for: date) else { return MonthShapes(month: date, days: [:]) }
        let now = calendar.startOfDay(for: context.now()), isCurrent = span.contains(now)
        var month: MonthShapes
        if let known = months[span.start] { month = known } else {
            Speed.begin(.month)
            var days: [Date: MonthShapes.Small] = [:], day = span.start
            while day < span.end, day < now {
                if let facts = facts[context.day(day)] { days[day] = MonthShapes.Small(DayShape(facts.input(at: day, sessions: counts, calendar: calendar)), facts.body) }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
            month = MonthShapes(month: span.start, days: days, isLoaded: isRead(span))
            months[span.start] = month
            Speed.end(.month)
        }
        if isCurrent, let shape = today.value, let small = MonthShapes.Small(shape, body.value) {
            var days = month.days
            days[now] = small
            month = MonthShapes(month: month.month, days: days, isLoaded: month.isLoaded)
        }
        return month
    }

    private var windowStart: Date { context.daysAgo(Self.window) }
    private func key(_ month: Date) -> String { context.day(month).text }
    private func isRead(_ month: DateInterval) -> Bool { month.start >= windowStart && fuel.lastLoaded != nil || monthsRead[key(month.start)] != nil }

    /// What the panel of a part offers, most useful first.
    func actions(for part: DayPart, on day: Date? = nil, inSession: Bool = false) -> [PartAction] {
        let day = day ?? context.now(), calendar = context.calendar
        var moment = PartAction.Moment(day: day, isToday: calendar.isDate(day, inSameDayAs: context.now()), isInSession: inSession, tracksFood: preferences.current.tracksFood, hasFoodTarget: fuel.goal != nil)
        moment.hasMeasuredNight = recovery.vitals[.sleepHours]?.days.contains { calendar.isDate($0.day, inSameDayAs: day) && $0.source != .manual } ?? false
        moment.hasMeals = !fuel.meals.isEmpty
        moment.sports = suggestions.sports
        moment.checklist = suggestions.openChecklist
        if case .steps = facts[context.day(day)]?.goal { moment.hasGoal = true }
        return PartAction.all(for: part, moment)
    }

    /// True once for a day that is complete, so the celebration doesn't repeat after the app was closed.
    func takeCelebration() -> Bool {
        let stamp = context.day(context.now())
        guard today.value?.isComplete == true, context.setting("celebrated", DayStamp?.none) != stamp else { return false }
        context.set(stamp, "celebrated")
        return true
    }

    // MARK: - Today

    /// Reads the clock again. Call it when the app becomes active, because a new day can have begun.
    func refresh() { update() }

    /// Finishes everything that was entered before this call, for tests and widgets.
    func settle() async {
        update()
        while let running = catchingUp { await running.value }
    }

    private func follow() {
        withObservationTracking { update() } onChange: { [weak self] in
            // The new value is there in the next turn.
            Task { @MainActor in self?.follow() }
        }
    }

    private var counts: [Date: Int] { sessions.mapValues(\.count) }

    private func readSessions() {
        let calendar = context.calendar
        guard sessionsRevision != history.revision || sessionsCalendar != calendar else { return }
        (sessionsRevision, sessionsCalendar) = (history.revision, calendar)
        sessions = Dictionary(grouping: history.current.loads.map(\.start)) { AthleteDay.of($0, calendar: calendar) }
        months = [:]
    }

    private var sources: DaySources {
        let choice = preferences.current
        var sources = DaySources(calendar: context.calendar, now: context.now(), readings: recovery.readings, sleepingPulse: recovery.pulse, choices: recovery.choices, meals: fuel.meals, targets: fuel.targets)
        sources.currentTarget = fuel.target
        sources.modes = recovery.modes
        sources.sleepNeed = recovery.sleepNeed
        sources.weeklyTarget = weeklyTarget()
        sources.tracksFood = choice.tracksFood
        sources.hidesGoal = choice.hidesGoal
        sources.hasFood = fuel.lastLoaded != nil
        sources.hasBody = recovery.lastLoaded != nil
        sources.steps = goals.corner
        return sources
    }

    private func update() {
        let sources = sources, calendar = context.calendar, stamp = context.day(sources.now), date = calendar.startOfDay(for: sources.now)
        readSessions()
        let meals = sources.meals(facts), hasTraining = history.lastLoaded != nil
        if sources.hasFood || sources.hasBody || hasTraining || !sources.meals.isEmpty || !sources.readings.isEmpty, let new = sources.facts(stamp, meals: meals[stamp] ?? [], keeping: facts[stamp]) {
            let changed = facts[stamp] != new
            facts[stamp] = new
            var input = new.input(at: date, sessions: counts, calendar: calendar)
            // Until the log was read, a finished session on the saved shape stays finished.
            if !hasTraining, let old = shown?.shape[.training], old.isDone { input.training = old.target == 0 ? .rest : .trained }
            input.sessionProgress = sessionProgress
            input.recovery = recovery.score.value
            input.body = !sources.hasBody && recovery.body.value == nil ? lastBody ?? .loading : recovery.body
            input.usual = sources.usual(before: date, facts: facts, meals: meals, sessions: sessions)
            let shape = DayShape(input)
            let isOffline = if case .offline = fuel.state { true } else if case .offline = history.state { true } else { false }
            show(isOffline ? .offline(shape) : sources.hasFood && sources.hasBody && hasTraining ? .ready(shape) : .stale(shape, lastUpdated: sources.now), input.body)
            if changed || shown?.shape != shape {
                shown = Shown(facts: new, shape: shape)
                keepToday()
            }
        }
        readOlderEntries()
        catchUp(sources, meals: meals, today: stamp)
    }

    private func show(_ shape: ViewState<DayShape>, _ response: ViewState<BodyResponse>) {
        // Compared with copies, so that this store doesn't follow itself.
        if lastToday != shape {
            let isNew = lastToday?.value != shape.value
            lastToday = shape
            today = shape
            if isNew { Speed.end(.save) }
        }
        if lastBody != response {
            lastBody = response
            body = response
        }
    }

    // MARK: - The days before

    /// Works out the days that the food store still has. Days that ended keep what was decided then.
    private func catchUp(_ sources: DaySources, meals: [DayStamp: [MealMemory.Item]], today: DayStamp) {
        guard sources.hasFood || sources.hasBody else { return }
        // Something eaten today changes no other day.
        var inputs = sources
        inputs.now = context.calendar.startOfDay(for: sources.now)
        inputs.meals = meals.filter { $0.key != today }.values.joined().sorted { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
        inputs.steps[today] = nil
        guard inputs != past, catchingUp == nil else { return }
        past = inputs
        let window = Self.window, sources = inputs
        catchingUp = Task { [weak self] in
            await self?.openCache()
            guard let old = self?.facts else { return }
            let found = await Task.detached(priority: .utility) { () -> [DayFacts] in
                let meals = sources.meals(old)
                return (1...window).compactMap { back in
                    guard let date = sources.calendar.date(byAdding: .day, value: -back, to: sources.now) else { return nil }
                    let stamp = DayStamp(date, calendar: sources.calendar), before = old[stamp]
                    return sources.facts(stamp, meals: meals[stamp] ?? [], keeping: before).flatMap { $0 == before ? nil : $0 }
                }
            }.value
            guard let self else { return }
            take(found)
            catchingUp = nil
            // Something can have changed in the meantime, and the usual values follow from these days.
            update()
        }
    }

    private func take(_ found: [DayFacts]) {
        guard !found.isEmpty else { return }
        for day in found { facts[day.day] = day }
        months = [:]
        revision += 1
        keep()
    }

    /// Reads a month that is older than the food store goes. Gives the reason when it can't.
    @discardableResult
    func load(month date: Date, again: Bool = false) async -> Problem? {
        let calendar = context.calendar
        guard let span = calendar.dateInterval(of: .month, for: date), span.start < windowStart, !loading.contains(span.start) else { return nil }
        await openCache()
        // Another phone can have changed an old day, so a month is read again after a week.
        if !again, let read = monthsRead[key(span.start)], context.now().timeIntervalSince(read) < 7 * 86_400 { return nil }
        loading.insert(span.start)
        defer { loading.remove(span.start) }
        let end = min(span.end, windowStart)
        do {
            await history.load()
            let backend = context.backend, mine = context.mine
            // A day on a journey can begin or end hours before or after a day at home.
            let rows = try await backend.rows(Tables.meals, [mine, .atLeast("logged_at", span.start.addingTimeInterval(-86_400)), .before("logged_at", span.end.addingTimeInterval(86_400))])
            var sources = sources
            sources.meals = FuelStore.items(rows)
            (sources.hasFood, sources.hasBody) = (true, true)
            // The strap's days and typed nights are all here already. Apple Health is asked for the older ones.
            let before = calendar.date(byAdding: .day, value: -29, to: span.start) ?? span.start
            let known = sources.readings.filter { $0.source == .whoop || $0.source == .manual }, typed = Set(known.filter { $0.source == .manual && $0.vital == .sleepHours }.map(\.day))
            sources.readings = known + (await context.health.readings(in: DateInterval(start: before, end: end))).filter { $0.vital != .sleepHours || !typed.contains($0.day) }
            readSessions()
            let old = facts, all = sources
            let found = await Task.detached(priority: .userInitiated) { () -> [DayFacts] in
                let meals = all.meals(old)
                var found: [DayFacts] = [], day = span.start
                while day < end {
                    let stamp = DayStamp(day, calendar: all.calendar)
                    if let new = all.facts(stamp, meals: meals[stamp] ?? [], keeping: old[stamp]), new != old[stamp] { found.append(new) }
                    guard let next = all.calendar.date(byAdding: .day, value: 1, to: day) else { break }
                    day = next
                }
                return found
            }.value
            monthsRead[key(span.start)] = context.now()
            months[span.start] = nil
            take(found)
            if found.isEmpty { revision += 1; keep() }
            return nil
        } catch { return Problem(error) }
    }

    /// Reads the last twelve months one after another, so the calendar works without a connection later.
    func readYear() async {
        for back in 2...12 {
            guard !Task.isCancelled, let month = context.calendar.date(byAdding: .month, value: -back, to: context.now()) else { return }
            if await load(month: month) != nil { return }
        }
    }

    /// Call it after an entry of an older day was changed by another service.
    func changed(on date: Date) async {
        if date >= windowStart { await fuel.load() } else { await load(month: date, again: true) }
    }

    /// A meal added to a day that the food store doesn't keep.
    private func readOlderEntries() {
        let start = windowStart
        let added = fuel.meals.filter { $0.date < start && !older.contains($0.id) }
        guard !added.isEmpty else { return }
        older.formUnion(added.map(\.id))
        let calendar = context.calendar, dates = Set(added.compactMap { calendar.dateInterval(of: .month, for: $0.date)?.start })
        Task { [weak self] in
            await self?.context.sync.settle()
            for date in dates { await self?.load(month: date, again: true) }
        }
    }

    // MARK: - On the phone

    private func openCache() async {
        guard !isOpen else { return }
        isOpen = true
        guard let saved = await cache.read()?.value else { return }
        for day in saved.facts where facts[day.day] == nil { facts[day.day] = day }
        monthsRead.merge(saved.months) { mine, _ in mine }
        months = [:]
        revision += 1
    }

    @ObservationIgnored private var keeping: Task<Void, Never>?

    /// Several changes in a row are written once.
    private func keep() {
        guard keeping == nil else { return }
        keeping = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard let self else { return }
            await openCache()
            keeping = nil
            await cache.write(Saved(facts: facts.values.sorted { $0.day < $1.day }, months: monthsRead), at: context.now())
        }
    }

    @ObservationIgnored private var keepingToday: Task<Void, Never>?

    /// One after another, so an older shape never replaces a newer one.
    private func keepToday() {
        guard let shown else { return }
        let date = context.now(), before = keepingToday
        keepingToday = Task { [first] in
            await before?.value
            await first.write(shown, at: date)
        }
    }

    /// Waits until the copies on this phone are written.
    func saved() async {
        await keeping?.value
        await keepingToday?.value
    }
}
