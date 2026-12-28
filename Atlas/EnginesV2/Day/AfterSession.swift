import Foundation

/// Three questions after a workout. Each answer is saved on its own, so closing the sheet loses nothing.
struct AfterSession: Codable, Equatable, Identifiable, Sendable {
    enum Feel: String, Codable, CaseIterable, Sendable { case flat, normal, strong }
    /// Later the memory of it fades, so Atlas doesn't ask any more.
    static let askWithin: TimeInterval = 12 * 3_600

    let workout: UUID
    let title: String
    /// From 1 to 10.
    var effort: Int?
    var feel: Feel?
    /// An empty list means nothing is sore. Nil means the person didn't answer.
    var sore: [BodyRegion]?
    /// The person closed the questions.
    var isClosed = false
    /// The document's own ID. The server takes each ID once, and the workout has its own already.
    var id: UUID { EnduranceStore.linked(workout, "after") }
    var isAnswered: Bool { effort != nil && feel != nil && sore != nil }
}

/// A workout that a device recorded and nobody logged. Atlas offers it once.
struct UnloggedSession: Codable, Equatable, Identifiable, Sendable {
    static let shortest = 15.0
    static let newest: TimeInterval = 48 * 3_600

    let id: UUID
    let source: DataSource
    let discipline: Discipline
    let start: Date
    let end: Date
    var energyKcal: Double?
    var distanceKm: Double?
    /// The workout's ID in Apple Health. Saved with it, Health's own entry doesn't show up a second time.
    var healthID: UUID?
    var minutes: Int { Int((end.timeIntervalSince(start) / 60).rounded()) }

    /// Workouts of the last two days that no Atlas workout covers, the newest first. `health` and `strap` can hold the same one, and it counts once.
    /// Only sports that Atlas can log. A walk that a watch noticed by itself is no question worth asking.
    static func find(health: [RecordedSession], strap: [RecordedSession], logged: [DateInterval], dismissed: [DateInterval], now: Date) -> [UnloggedSession] {
        let covered = logged + dismissed
        let recent = (health + strap).filter { $0.discipline != nil && $0.end <= now && now.timeIntervalSince($0.end) <= newest && $0.end > $0.start }
        return SessionMerge.merge(recent).map(\.session).compactMap { session in
            let time = DateInterval(start: session.start, end: session.end)
            guard session.minutes >= shortest, let discipline = session.discipline, !covered.contains(where: { SessionMerge.isSameTime($0, time) }) else { return nil }
            let twin = health.first { $0.id == session.id } ?? health.first { $0.end > $0.start && SessionMerge.isSameTime(DateInterval(start: $0.start, end: $0.end), time) }
            return UnloggedSession(id: session.id, source: session.source, discipline: discipline, start: session.start, end: session.end, energyKcal: session.energyKcal,
                                   distanceKm: session.distanceKm, healthID: twin?.id)
        }.sorted { $0.start > $1.start }
    }
}
