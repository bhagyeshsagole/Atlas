import Foundation

/// One lift from its first session to today, both ends with their dates.
struct ThenAndNow: Equatable, Identifiable, Sendable {
    struct Mark: Equatable, Sendable { let kg: Double, date: Date }

    let lift: UUID
    let name: String
    let sessions: Int
    let first: Mark
    /// The best of the last four weeks, or the last session when it is longer ago.
    let now: Mark
    var id: UUID { lift }
    var gained: Double { now.kg - first.kg }

    /// Every lift with an estimate from at least two days. Squat, bench press and deadlift come first, then the ones with the most sessions.
    static func all(_ log: StrengthLog, names: [UUID: String], now: Date, calendar: Calendar = .current) -> [ThenAndNow] {
        let recent = calendar.date(byAdding: .day, value: -28, to: now) ?? now
        func order(_ item: ThenAndNow) -> Int { BigLift(name: item.name).flatMap { BigLift.allCases.firstIndex(of: $0) } ?? BigLift.allCases.count }
        return names.keys.filter { log.points.lifts.lead(of: $0) == $0 }.compactMap { lift -> ThenAndNow? in
            // A long set says too little about a maximum.
            let marks = (log.points[lift] ?? []).filter { $0.confidence > .low && $0.date <= now }.compactMap { point in point.oneRepMax.map { Mark(kg: $0, date: point.date) } }.sorted { $0.date < $1.date }
            guard let first = marks.first, let last = marks.last, !calendar.isDate(first.date, inSameDayAs: last.date) else { return nil }
            let later = marks.filter { !calendar.isDate($0.date, inSameDayAs: first.date) }
            let best = later.filter { $0.date >= recent }.max { ($0.kg, $0.date) < ($1.kg, $1.date) } ?? last
            return ThenAndNow(lift: lift, name: names[lift] ?? "", sessions: marks.count, first: first, now: best)
        }
        .sorted { (order($0), -$0.sessions, $0.name) < (order($1), -$1.sessions, $1.name) }
    }
}
