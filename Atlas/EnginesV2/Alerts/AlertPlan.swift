import Foundation

/// Decides which notifications go out. Every feature proposes, and this picks a few.
struct AlertPlan: Equatable, Sendable {
    enum Topic: String, Codable, CaseIterable, Sendable {
        case restOver, hangTimer, raceFuel, coachMessage, checkIn, morningBrief, trainingDay, bedtime, loadChange, projectReset, raceCountdown, retest, weeklyDigest, friend, nudge, goalStep, goalMark

        /// Timers the athlete started. They always arrive and use none of the daily budget.
        var isTimer: Bool { [.restOver, .hangTimer, .raceFuel].contains(self) }

        /// All goals together get one alert on a day.
        var isGoal: Bool { self == .goalStep || self == .goalMark }

        var priority: Int {
            switch self {
            case .restOver, .hangTimer, .raceFuel: 100
            case .coachMessage: 90
            case .checkIn, .raceCountdown: 70
            case .morningBrief: 65
            case .goalMark: 60
            case .bedtime, .trainingDay, .goalStep: 55
            case .loadChange, .projectReset, .retest: 45
            case .weeklyDigest: 40
            case .friend: 30
            case .nudge: 20
            }
        }

        /// The shortest time between two alerts of the same topic.
        var cooldown: TimeInterval {
            switch self {
            case .restOver, .hangTimer, .raceFuel, .coachMessage: 0
            case .friend: 2 * 3_600
            case .nudge: 24 * 3_600
            case .loadChange, .projectReset: 72 * 3_600
            case .retest, .weeklyDigest: 6 * 86_400
            default: 20 * 3_600
            }
        }
    }

    struct Item: Equatable, Identifiable, Sendable {
        /// The same thing always has the same ID, so planning again replaces it instead of adding another.
        let id: String
        let topic: Topic
        var fireAt: Date
        /// After this moment it is no use.
        var expiresAt: Date?
    }

    enum Skipped: String, Equatable, Sendable { case turnedOff, past, duplicate, cooldown, budget, expired, activeSession }

    static let dailyBudget = 4

    let send: [Item]
    let skipped: [String: Skipped]

    /// `delivered` is what already went out. `quietEnd` gives the end of the athlete's do-not-disturb hours when a moment falls inside them.
    static func make(_ proposed: [Item], delivered: [(topic: Topic, id: String, date: Date)], off: Set<Topic> = [], now: Date,
                     inSession: Bool = false, calendar: Calendar = .current, quietEnd: (Date) -> Date?) -> AlertPlan {
        var send: [Item] = [], skipped: [String: Skipped] = [:]
        var seen = Set(delivered.map(\.id)), history = delivered.map { ($0.topic, $0.date) }
        var perDay = Dictionary(grouping: delivered.filter { !$0.topic.isTimer }) { calendar.startOfDay(for: $0.date) }.mapValues(\.count)
        for var item in proposed.sorted(by: { ($1.topic.priority, $0.fireAt, $0.id) < ($0.topic.priority, $1.fireAt, $1.id) }) {
            func skip(_ reason: Skipped) { if skipped[item.id] == nil, !send.contains(where: { $0.id == item.id }) { skipped[item.id] = reason } }
            if off.contains(item.topic) { skip(.turnedOff); continue }
            if seen.contains(item.id) { skip(.duplicate); continue }
            if item.fireAt < now.addingTimeInterval(-60) { skip(.past); continue }
            if !item.topic.isTimer {
                if inSession, item.fireAt.timeIntervalSince(now) < 60, item.topic != .coachMessage { skip(.activeSession); continue }
                if let end = quietEnd(item.fireAt) { item.fireAt = end }
                if let expires = item.expiresAt, item.fireAt > expires { skip(.expired); continue }
                if history.contains(where: { $0.0 == item.topic && abs(item.fireAt.timeIntervalSince($0.1)) < item.topic.cooldown }) { skip(.cooldown); continue }
                let day = calendar.startOfDay(for: item.fireAt)
                if item.topic.isGoal, history.contains(where: { $0.0.isGoal && calendar.startOfDay(for: $0.1) == day }) { skip(.cooldown); continue }
                if perDay[day, default: 0] >= dailyBudget { skip(.budget); continue }
                perDay[day, default: 0] += 1
            }
            seen.insert(item.id)
            history.append((item.topic, item.fireAt))
            send.append(item)
        }
        return AlertPlan(send: send.sorted { ($0.fireAt, $0.id) < ($1.fireAt, $1.id) }, skipped: skipped)
    }
}
