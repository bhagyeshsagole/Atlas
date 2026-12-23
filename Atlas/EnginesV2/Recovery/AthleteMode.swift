import Foundation

enum BodyRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case fingers, elbow, shoulder, upperBack, lowerBack, hip, knee, shin, achilles, calf, hamstring, quads, chest, wrist
    var id: Self { self }

    /// The parts of training that load this region.
    var loads: Set<LoadRegion> {
        switch self {
        case .fingers, .wrist: [.grip]
        case .elbow: [.grip, .pull, .push]
        case .shoulder, .chest: [.push, .shoulders]
        case .upperBack: [.pull]
        case .lowerBack: [.core, .legs]
        case .hip, .knee, .shin, .achilles, .calf, .hamstring, .quads: [.legs]
        }
    }
}

/// A period when normal expectations don't apply. Atlas changes what it suggests and asks for no streak.
struct AthleteMode: Codable, Equatable, Identifiable, Sendable {
    enum Kind: Codable, Equatable, Sendable {
        case sick, travel, vacation
        case injury(BodyRegion)
    }

    let id: UUID
    let kind: Kind
    let start: Date
    /// Nil while it lasts.
    var end: Date?

    func covers(_ date: Date, calendar: Calendar = .current) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= calendar.startOfDay(for: start) && end.map { day <= calendar.startOfDay(for: $0) } ?? true
    }

    /// Being ill or in another time zone changes heart rate and sleep. An injury doesn't.
    var changesBaseline: Bool { kind == .sick || kind == .travel }
    var pausesStreak: Bool { true }
}

extension [AthleteMode] {
    /// Days to leave out of a baseline.
    func baselineGaps(through now: Date, calendar: Calendar = .current) -> Set<Date> {
        var days: Set<Date> = []
        for mode in self where mode.changesBaseline {
            var day = calendar.startOfDay(for: mode.start)
            let last = Swift.min(mode.end ?? now, now)
            while day <= last {
                days.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return days
    }

    /// How a planned session should change. Nil when nothing stands in the way.
    func change(for session: SessionPlan, on date: Date, calendar: Calendar = .current) -> ModeChange? {
        let active = filter { $0.covers(date, calendar: calendar) }
        if active.contains(where: { $0.kind == .sick }) { return .rest }
        for case .injury(let region) in active.map(\.kind) where !region.loads.isDisjoint(with: session.regions) { return .soften(region) }
        return active.contains { $0.kind == .travel || $0.kind == .vacation } ? .minimalEquipment : nil
    }
}

enum ModeChange: Equatable, Sendable {
    case rest
    /// Offer lighter versions and other movements. The athlete still decides.
    case soften(BodyRegion)
    case minimalEquipment
}

/// Weeks in a row with training. A paused week neither adds to the streak nor ends it.
enum PausableStreak {
    static func weeks(_ trained: [Date], modes: [AthleteMode] = [], now: Date, calendar: Calendar = .current) -> Int {
        var calendar = calendar
        calendar.firstWeekday = 2
        func week(_ date: Date) -> DateInterval? { calendar.dateInterval(of: .weekOfYear, for: date) }
        let done = Set(trained.filter { $0 <= now }.compactMap { week($0)?.start })
        guard var current = week(now), let first = done.min() else { return 0 }
        var count = done.contains(current.start) ? 1 : 0
        // This week isn't over, so an empty one doesn't end anything yet.
        while let previous = calendar.date(byAdding: .day, value: -7, to: current.start).flatMap(week), previous.start >= first {
            current = previous
            if done.contains(current.start) { count += 1; continue }
            let middle = current.start.addingTimeInterval(current.duration / 2)
            guard modes.contains(where: { mode in
                mode.covers(current.start, calendar: calendar) || mode.covers(middle, calendar: calendar) || mode.covers(current.end.addingTimeInterval(-1), calendar: calendar)
            }) else { break }
        }
        return count
    }
}
