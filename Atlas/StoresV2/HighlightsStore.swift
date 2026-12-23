import Foundation
import Observation

/// The playful part. Everything here comes from the athlete's own log, and each piece is off until they turn it on.
@MainActor @Observable
final class HighlightsStore {
    enum Piece: String, Codable, CaseIterable, Sendable { case comparisons, archetype, badges, ghost, songs, wrapped }

    private(set) var on: Set<Piece>
    /// Moments the athlete has seen. Each is shown once.
    private var seen: Set<String>
    /// Kept once it is earned, because nights are only read for the last weeks.
    private var steadySleepOn: Date?

    private let context: AthleteContext
    private let history: HistoryStore
    private let recovery: RecoveryStore

    init(_ context: AthleteContext, history: HistoryStore, recovery: RecoveryStore) {
        self.context = context
        self.history = history
        self.recovery = recovery
        on = context.setting("highlights", [])
        seen = context.setting("seenMoments", [])
        steadySleepOn = context.setting("steadySleep", nil)
    }

    /// Looks at the nights after they were loaded.
    func noteSleep() {
        guard steadySleepOn == nil, let day = Badge.steadySleep(recovery.nights, calendar: context.calendar) else { return }
        steadySleepOn = day
        context.set(steadySleepOn, "steadySleep")
    }

    func set(_ piece: Piece, on isOn: Bool) {
        if isOn { on.insert(piece) } else { on.remove(piece) }
        context.set(on, "highlights")
    }

    func wrapped(_ period: DateInterval) -> ViewState<Wrapped> { history.state.then { Wrapped.build($0.facts, period: period, calendar: context.calendar) } }
    /// Nil until there is enough training to say something.
    var archetype: Archetype? { on.contains(.archetype) ? Archetype.of(history.current.facts, now: context.now(), calendar: context.calendar) : nil }
    var badges: [Badge] {
        guard on.contains(.badges) else { return [] }
        let log = history.current, shoes = context.records.list(.shoe)
        let sources = Badge.Sources(sets: log.sets, names: log.exercises.mapValues(\.name), climbs: log.climbs, runs: log.runs, swimTests: context.records.list(.swimTest),
                                    bricks: context.records.list(.brick), steadySleepOn: steadySleepOn, shoes: ShoeStory.hallOfFame(shoes, runs: log.runs))
        return (Badge.earned(log.facts, calendar: context.calendar) + Badge.earned(from: sources)).sorted { $0.earnedOn < $1.earnedOn }
    }

    func comparison(for workout: UUID) -> Comparison? {
        guard on.contains(.comparisons), let fact = history.current.facts.first(where: { $0.id == workout }) else { return nil }
        if let kg = fact.volumeKg { return .of(kg, .kilograms) }
        if let meters = fact.meters { return .of(meters, .meters, swimming: fact.discipline == .swimming) }
        return fact.climbedMeters.flatMap { .of($0, .climbed) }
    }

    /// Runs of about the same length to race against, fastest first.
    func ghosts(meters: Double) -> [RunRecord] {
        guard on.contains(.ghost) else { return [] }
        return history.current.runs.filter { $0.isMeasured && abs($0.meters - meters) / meters < 0.05 }.sorted { $0.seconds / $0.meters < $1.seconds / $1.meters }
    }

    func save(song: String?, vibe: String?, for workout: UUID) {
        var extras = history.extras(workout)
        extras.song = song.map { String($0.prefix(200)) }
        extras.vibe = vibe.map { String($0.prefix(500)) }
        history.save(extras)
    }

    // MARK: - Moments after a session

    /// What a saved session achieved. The same session always gives the same moments.
    func moments(for workout: UUID) -> (hero: MilestoneEvent?, rest: [MilestoneEvent]) {
        let history = history.current
        guard let fact = history.facts.first(where: { $0.id == workout }) else { return (nil, []) }
        var events = [MilestoneEvent(id: "done-\(workout)", kind: .sessionDone(fact.discipline), date: fact.date)]
        for (exercise, records) in history.log.records {
            for record in records where record.workout == workout {
                events.append(.init(id: "record-\(record.kind.rawValue)-\(exercise)-\(workout)",
                                    kind: .strengthRecord(record.kind, exercise: exercise, value: record.value, previous: record.previous), date: fact.date))
            }
        }
        let climbs = history.climbs.filter { $0.session == workout && $0.outcome.isSend }
        for climb in climbs {
            let before = history.climbs.contains { $0.scale == climb.scale && $0.grade == climb.grade && $0.outcome.isSend && $0.date < climb.date }
            if let project = climb.project { events.append(.init(id: "project-\(project)", kind: .projectSent(project), date: climb.date)) }
            else if !before { events.append(.init(id: "first-\(climb.scale.rawValue)-\(climb.grade)", kind: .firstSend(grade: climb.grade), date: climb.date)) }
            else if climb.outcome != .send { events.append(.init(id: "flash-\(climb.id)", kind: .flash(grade: climb.grade), date: climb.date)) }
        }
        if let meters = fact.meters {
            let earlier = history.facts.filter { $0.discipline == fact.discipline && $0.date < fact.date }.compactMap(\.meters).max()
            if let earlier, meters > earlier { events.append(.init(id: "distance-\(workout)", kind: .distanceRecord(fact.discipline, meters: meters), date: fact.date)) }
        }
        if let race = context.records.list(.race).first(where: { $0.workout == workout }) { events.append(.init(id: "race-\(race.id)", kind: .raceDone(race.id), date: fact.date)) }
        for badge in badges where context.calendar.isDate(badge.earnedOn, inSameDayAs: fact.date) { events.append(.init(id: "badge-\(badge.kind.rawValue)", kind: .badge(badge.kind), date: badge.earnedOn)) }
        return MilestoneEvent.present(events, seen: seen)
    }

    func markSeen(_ events: [MilestoneEvent]) {
        seen.formUnion(events.map(\.id))
        context.set(seen, "seenMoments")
    }
}
