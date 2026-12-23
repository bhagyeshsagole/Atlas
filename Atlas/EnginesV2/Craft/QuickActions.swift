import Foundation

/// The few actions worth offering right now, for the quick log button, Home Screen shortcuts and widgets.
enum QuickAction: Hashable, Sendable {
    case resume
    case start(Discipline)
    case logMeal, logWater, logCaffeine, logWeight, journal, checklist(UUID), hangTimer

    struct Moment: Sendable {
        var now: Date
        var disciplines: ActiveDisciplines
        var isInSession = false
        /// Start times of recent sessions.
        var recent: [(discipline: Discipline, start: Date)] = []
        var lastMeal: Date?
        var journaledToday = false
        var weighedToday = false
        /// A race today or tomorrow with an unfinished list.
        var checklist: UUID?
    }

    /// The most useful action first. Every action stays reachable from its own screen.
    static func suggest(_ moment: Moment, limit: Int = 4, calendar: Calendar = .current) -> [QuickAction] {
        var actions: [QuickAction] = []
        if moment.isInSession { actions.append(.resume) }
        if let list = moment.checklist { actions.append(.checklist(list)) }
        let hour = calendar.component(.hour, from: moment.now)
        if !moment.isInSession {
            // What the athlete usually does at this time of this weekday counts most, then how often they do it.
            var points: [Discipline: Double] = [:]
            for session in moment.recent where moment.disciplines.shows(session.discipline) && session.start < moment.now {
                let sameDay = calendar.component(.weekday, from: session.start) == calendar.component(.weekday, from: moment.now)
                let gap = abs(calendar.component(.hour, from: session.start) - hour)
                points[session.discipline, default: 0] += 1 + (sameDay ? 2 : 0) + (min(gap, 24 - gap) <= 2 ? 2 : 0)
            }
            let ranked = points.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map(\.key)
            let first = Discipline.allCases.filter { $0 != .triathlon && moment.disciplines.shows($0) && !ranked.contains($0) }
            actions += (ranked + first).prefix(ranked.isEmpty ? 1 : 2).map(QuickAction.start)
        }
        if moment.lastMeal.map({ moment.now.timeIntervalSince($0) > 3 * 3_600 }) ?? true { actions.append(.logMeal) }
        if hour < 11, !moment.weighedToday { actions.append(.logWeight) }
        if hour >= 20, !moment.journaledToday { actions.append(.journal) }
        actions += [.logWater, .logMeal]
        var seen: Set<QuickAction> = []
        return Array(actions.filter { seen.insert($0).inserted }.prefix(max(1, limit)))
    }
}
