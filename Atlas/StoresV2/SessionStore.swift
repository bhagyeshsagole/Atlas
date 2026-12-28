import Foundation
import Observation

/// The three questions after a workout, and workouts that only a device knows about.
@MainActor @Observable
final class SessionStore {
    private var recorded: [RecordedSession] = []
    private var dismissed: [DateInterval] { didSet { context.set(dismissed, "dismissedSessions") } }
    private let context: AthleteContext
    private let history: HistoryStore
    private let journal: JournalStore

    init(_ context: AthleteContext, history: HistoryStore, journal: JournalStore) {
        self.context = context
        self.history = history
        self.journal = journal
        dismissed = context.setting("dismissedSessions", [])
    }

    func load() async {
        let since = context.now().addingTimeInterval(-UnloggedSession.newest)
        let found = await context.health.workouts(in: DateInterval(start: since, end: context.now()))
        if found != recorded { recorded = found }
        if dismissed.contains(where: { $0.end < since }) { dismissed.removeAll { $0.end < since } }
    }

    // MARK: - After a workout

    private func saved(_ workout: UUID) -> AfterSession? { context.records.list(.afterSession).first { $0.workout == workout } }

    /// Open it after the summary. Nil when the person answered or closed it before, on any phone, or when the workout ended too long ago.
    func questions(after workout: UUID, title: String) -> AfterSession? {
        let row = history.current.workouts.last { $0.id == workout }
        let end = row.map { $0.endedAt ?? $0.startedAt.addingTimeInterval($0.seconds ?? 0) } ?? context.now()
        guard context.now().timeIntervalSince(end) <= AfterSession.askWithin else { return nil }
        var session = saved(workout) ?? AfterSession(workout: workout, title: title)
        guard !session.isClosed, !session.isAnswered else { return nil }
        // Another page can have asked for the effort already.
        session.effort = session.effort ?? history.current.extras[workout]?.effort.map { Int($0.rounded()) }
        return session
    }

    /// Call it after each tap. It saves what changed, with or without a connection.
    func save(_ session: AfterSession) {
        let before = saved(session.workout)
        guard session != before else { return }
        context.records.save(session, .afterSession, happenedAt: context.now())
        if let effort = session.effort, (1...10).contains(effort), history.current.extras[session.workout]?.effort != Double(effort) {
            var extras = history.extras(session.workout)
            extras.effort = Double(effort)
            history.save(extras)
        }
        if session.sore != before?.sore, let region = session.sore?.first { note(region, after: session.workout) }
    }

    /// The person swiped the questions away. They don't come back for this workout.
    func close(_ session: AfterSession) {
        var session = session
        session.isClosed = true
        save(session)
    }

    /// The journal keeps one sore place for each day. What the person wrote there themselves stays.
    private func note(_ region: BodyRegion, after workout: UUID) {
        // An unread journal could hold a note that this would replace.
        if case .loading = journal.state {
            Task { await journal.open(); write(region, after: workout) }
        } else { write(region, after: workout) }
    }

    private func write(_ region: BodyRegion, after workout: UUID) {
        let day = history.current.workouts.last { $0.id == workout }?.startedAt ?? context.now()
        var entry = journal.entries(on: day).first { $0.tag == .soreness } ?? JournalEntry(day: day, tag: .soreness)
        guard entry.level == nil, entry.note == nil, entry.region != region else { return }
        entry.region = region
        journal.set(entry, finishing: false)
    }

    // MARK: - Workouts that nobody logged

    /// The newest one, for one row on Today. Nil until the log was read, because it could be in there.
    var unlogged: UnloggedSession? {
        let log = history.current, now = context.now()
        guard history.lastLoaded != nil, !recorded.isEmpty || !log.strap.isEmpty else { return nil }
        // A day more than the offer lasts, for workouts that began before it.
        let since = now.addingTimeInterval(-UnloggedSession.newest - 86_400)
        let logged = log.workouts.reversed().prefix { $0.startedAt >= since }.map { DateInterval(start: $0.startedAt, duration: max(0, $0.seconds ?? 0)) }
        return UnloggedSession.find(health: recorded, strap: log.strap.filter { $0.start >= since }, logged: logged, dismissed: dismissed, now: now).first
    }

    func dismiss(_ session: UnloggedSession) { dismissed.append(DateInterval(start: session.start, end: session.end)) }

    /// Saves it as a workout with the times of the device. Two taps save it once.
    @discardableResult
    func add(_ session: UnloggedSession, title: String, sets: [FinishedSession.LoggedSet] = [], climbs: [ClimbEntry] = []) throws -> UUID {
        let id = EnduranceStore.linked(session.id, context.account.uuidString)
        var workout = FinishedSession(id: id, discipline: session.discipline, title: title, start: session.start, end: session.end, seconds: Int(session.end.timeIntervalSince(session.start)),
                                      sets: sets, climbs: climbs, meters: session.distanceKm.map { $0 * 1_000 })
        workout.healthID = session.healthID
        try history.save(workout)
        return id
    }
}
