import Foundation

/// The parts of the body that different sports share.
enum LoadRegion: String, Codable, CaseIterable, Identifiable, Sendable {
    case legs, push, pull, shoulders, grip, core
    var id: Self { self }
}

/// One finished session in units that every sport shares: minutes multiplied by effort from 1 to 10 (session RPE).
struct SessionLoad: Equatable, Identifiable, Sendable {
    let id: UUID
    let discipline: Discipline
    let start: Date
    let minutes: Double
    /// The athlete's own rating. Without one, a usual value for the sport is used and the load is an estimate.
    var effort: Double?
    /// Working sets by region, for lifting.
    var sets: [LoadRegion: Double] = [:]
    /// Fast running, race effort or limit climbing.
    var isHard = false

    static func usualEffort(_ discipline: Discipline) -> Double {
        switch discipline {
        case .lifting, .bouldering, .ropeClimbing: 6
        case .running, .swimming: 5
        case .cycling: 4
        case .triathlon: 6
        }
    }

    var isEstimate: Bool { effort == nil }
    var total: Double { max(0, minutes) * min(max(effort ?? Self.usualEffort(discipline), 1), 10) }

    /// How the load spreads over the body. Lifting follows its sets. The other sports use fixed shares, which are an estimate.
    var regions: [LoadRegion: Double] {
        let shares: [LoadRegion: Double]
        let setTotal = sets.values.reduce(0, +)
        switch discipline {
        case .lifting: shares = setTotal > 0 ? sets.mapValues { $0 / setTotal } : [:]
        case .running: shares = [.legs: 0.85, .core: 0.15]
        case .cycling: shares = [.legs: 0.9, .core: 0.1]
        case .swimming: shares = [.shoulders: 0.45, .pull: 0.3, .core: 0.15, .legs: 0.1]
        case .bouldering: shares = [.grip: 0.45, .pull: 0.3, .shoulders: 0.1, .core: 0.15]
        case .ropeClimbing: shares = [.grip: 0.4, .pull: 0.3, .legs: 0.15, .core: 0.15]
        case .triathlon: shares = [.legs: 0.65, .shoulders: 0.15, .pull: 0.1, .core: 0.1]
        }
        return shares.mapValues { $0 * total }
    }
}

/// Training of the last week against what the athlete is used to. It describes a change in load. Research doesn't
/// support reading an injury risk from this ratio, so nothing here claims one.
struct LoadTrend: Equatable, Sendable {
    static let required = 28

    enum Change: String, Sendable { case lighter, usual, higher, muchHigher }

    let week: Double
    /// The average week of the four weeks before.
    let usualWeek: Double
    let byDiscipline: [Discipline: Double]
    let change: Change
    let hasEstimates: Bool

    /// 0.2 means 20% more than usual.
    var difference: Double { usualWeek > 0 ? week / usualWeek - 1 : 0 }

    static func of(_ sessions: [SessionLoad], now: Date, calendar: Calendar = .current) -> ViewState<LoadTrend> {
        let past = sessions.filter { $0.start <= now }
        guard let first = past.map(\.start).min() else { return .empty }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: first), to: now).day ?? 0
        guard days >= required else { return .insufficientData(daysCollected: days, required: required) }
        guard let weekAgo = calendar.date(byAdding: .day, value: -7, to: now),
              let before = calendar.date(byAdding: .day, value: -35, to: now) else { return .empty }
        let recent = past.filter { $0.start > weekAgo }
        let earlier = past.filter { $0.start > before && $0.start <= weekAgo }
        let week = recent.map(\.total).reduce(0, +)
        // With less than five weeks of history, the average covers the days that exist.
        let weeks = min(4, max(1, Double(days - 7) / 7))
        let usual = earlier.map(\.total).reduce(0, +) / weeks
        let ratio = usual > 0 ? week / usual : week > 0 ? 2 : 1
        let change: Change = ratio < 0.8 ? .lighter : ratio <= 1.3 ? .usual : ratio <= 1.6 ? .higher : .muchHigher
        let trend = LoadTrend(week: week, usualWeek: usual,
                              byDiscipline: Dictionary(grouping: recent, by: \.discipline).mapValues { $0.map(\.total).reduce(0, +) },
                              change: change, hasEstimates: (recent + earlier).contains(where: \.isEstimate))
        guard trend.hasEstimates else { return .ready(trend) }
        return .estimated(trend, Estimate(confidence: .medium, method: "Minutes multiplied by effort. Sessions without a rating use a usual effort for the sport"))
    }
}
