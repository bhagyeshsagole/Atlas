import Foundation

/// One finished race for the logbook and for sharing.
struct RaceCard: Equatable, Identifiable, Sendable {
    let id: UUID
    let name: String
    let day: Date
    let distance: RaceDistance
    let result: Double
    let goal: Double?
    let parts: [TriathlonBudget.Part: Double]
    /// The fastest result at this distance up to that day. False for the first one, because there was nothing to beat.
    let isBest: Bool
    /// Below zero is faster than the earlier best.
    let changeFromBest: Double?

    var aheadOfGoal: Double? { goal.map { $0 - result } }

    /// Newest first. A race without a result stays out.
    static func logbook(_ races: [RaceEvent], splits: [UUID: TriathlonBudget] = [:]) -> [RaceCard] {
        var best: [RaceDistance: Double] = [:], cards: [RaceCard] = []
        for race in races.sorted(by: { $0.day < $1.day }) {
            guard let result = race.resultSeconds, result > 0 else { continue }
            // Two custom distances can't be compared.
            let earlier = race.distance == .custom ? nil : best[race.distance]
            cards.append(RaceCard(id: race.id, name: race.name, day: race.day, distance: race.distance, result: result, goal: race.goalSeconds,
                                  parts: splits[race.id]?.seconds ?? [:], isBest: earlier.map { result < $0 } ?? false, changeFromBest: earlier.map { result - $0 }))
            best[race.distance] = min(earlier ?? result, result)
        }
        return cards.reversed()
    }
}

/// A year of training by month and sport, with the share of each sport.
struct SeasonVolume: Equatable, Sendable {
    struct Month: Equatable, Identifiable, Sendable {
        let start: Date
        let hours: [Discipline: Double]
        /// Nil in months without a race ahead.
        let phase: SeasonPhase?
        var id: Date { start }
        var total: Double { hours.values.reduce(0, +) }
    }

    let months: [Month]
    /// Parts of the hours, adding up to 1.
    let share: [Discipline: Double]
    /// Parts of the training load, which counts how hard a session was. Two easy hours and one hard hour can weigh the same.
    let loadShare: [Discipline: Double]
    /// Some sessions have no rating, so a usual effort for the sport stands in.
    let isLoadEstimate: Bool
    var hours: Double { months.map(\.total).reduce(0, +) }

    static func year(of date: Date, facts: [SessionFacts], loads: [SessionLoad], season: Season, calendar: Calendar = .current) -> ViewState<SeasonVolume> {
        guard let year = calendar.dateInterval(of: .year, for: date) else { return .empty }
        let mine = facts.filter { $0.date >= year.start && $0.date < year.end }
        guard !mine.isEmpty else { return .empty }
        var months: [Month] = [], start = year.start, sums: [Discipline: Double] = [:]
        while start < year.end, let next = calendar.date(byAdding: .month, value: 1, to: start) {
            var hours: [Discipline: Double] = [:]
            for fact in mine where fact.date >= start && fact.date < next { hours[fact.discipline, default: 0] += fact.minutes / 60 }
            sums.merge(hours, uniquingKeysWith: +)
            let middle = start.addingTimeInterval(next.timeIntervalSince(start) / 2)
            months.append(Month(start: start, hours: hours, phase: season.phase(on: middle, calendar: calendar)))
            start = next
        }
        let total = sums.values.reduce(0, +)
        let ids = Set(mine.map(\.id)), used = loads.filter { ids.contains($0.id) }, load = used.map(\.total).reduce(0, +)
        return .ready(SeasonVolume(months: months, share: total > 0 ? sums.mapValues { $0 / total } : [:],
                                   loadShare: load > 0 ? Dictionary(grouping: used, by: \.discipline).mapValues { $0.map(\.total).reduce(0, +) / load } : [:],
                                   isLoadEstimate: used.contains(where: \.isEstimate)))
    }
}
