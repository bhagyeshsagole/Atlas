import Foundation

enum DayPhase: String, Codable, CaseIterable, Sendable {
    case dawn, morning, midday, dusk, night, activeSession, recoveryWindDown

    /// The clock decides, and a running session or the hour before bed goes first. `sunrise` and `sunset` replace the
    /// fixed hours when the app knows them.
    static func at(_ now: Date, inSession: Bool = false, bedtime: Date? = nil, sunrise: Date? = nil, sunset: Date? = nil,
                   calendar: Calendar = .current) -> DayPhase {
        if inSession { return .activeSession }
        if let bedtime, now < bedtime, bedtime.timeIntervalSince(now) <= 5_400 { return .recoveryWindDown }
        func time(_ hour: Int) -> Date { calendar.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? now }
        let up = sunrise ?? time(6), down = sunset ?? time(19)
        if now < up.addingTimeInterval(-3_600) { return .night }
        if now < up.addingTimeInterval(3_600) { return .dawn }
        if now < time(11) { return .morning }
        if now < down.addingTimeInterval(-3_600) { return .midday }
        return now < down.addingTimeInterval(3_600) ? .dusk : .night
    }

    /// From 0 to 1 through the day, for a slow change of light. Midnight is 0.
    static func progress(_ now: Date, calendar: Calendar = .current) -> Double {
        guard let day = calendar.dateInterval(of: .day, for: now) else { return 0 }
        return now.timeIntervalSince(day.start) / day.duration
    }
}

/// Everything from one day in order. Days are 23 or 25 hours long when the clock changes.
struct DayTimelineStream: Equatable, Sendable {
    struct Event: Equatable, Identifiable, Sendable {
        enum Kind: String, CaseIterable, Sendable { case wake, workout, climb, hangboard, meal, water, caffeine, supplement, tag, bedtime, planned, coachNote }
        let id: String
        let kind: Kind
        let start: Date
        var end: Date?
        var title: String
        var detail: String?
        var discipline: Discipline?
        /// The record behind it, to open from the timeline.
        var record: UUID?
        var isPlanned: Bool { kind == .planned || kind == .bedtime }
    }

    let day: DateInterval
    let events: [Event]

    /// Keeps events that touch the day. Repeats with the same ID appear once, with the newest values.
    init(day date: Date, events: [Event], calendar: Calendar = .current) {
        day = calendar.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 86_400)
        let range = day
        self.events = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { $1 }).values
            .filter { $0.start < range.end && ($0.end ?? $0.start) >= range.start }.sorted { ($0.start, $0.id) < ($1.start, $1.id) }
    }

    /// From 0 to 1, limited to the day.
    func position(_ date: Date) -> Double { min(max(date.timeIntervalSince(day.start) / day.duration, 0), 1) }
    func date(at position: Double) -> Date { day.start.addingTimeInterval(min(max(position, 0), 1) * day.duration) }

    /// The event under a finger, or the closest one within the reach.
    func nearest(to date: Date, reach: TimeInterval = 3_600) -> Event? {
        events.map { event -> (Event, TimeInterval) in
            if let end = event.end, date >= event.start, date <= end { return (event, 0) }
            return (event, min(abs(event.start.timeIntervalSince(date)), abs((event.end ?? event.start).timeIntervalSince(date))))
        }.filter { $0.1 <= reach }.min { $0.1 < $1.1 }?.0
    }

    /// The next thing that is planned, from now on.
    func next(after now: Date) -> Event? { events.first { $0.isPlanned && $0.start > now } }

    /// What the top of the day names: when the night ended, and then what comes next, or what came last if nothing is planned.
    /// `shown` leaves out the sports that the person hides.
    func headline(at now: Date, shown: [Event]) -> [Event] {
        let wake = shown.last { $0.kind == .wake }, next = next(after: now) ?? shown.last { $0.start <= now }
        return wake?.id == next?.id ? [next].compactMap(\.self) : [wake, next].compactMap(\.self)
    }
}
