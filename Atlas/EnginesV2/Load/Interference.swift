import Foundation

/// A session the athlete is about to do.
struct SessionPlan: Equatable, Sendable {
    let discipline: Discipline
    /// The parts it depends on.
    let regions: Set<LoadRegion>
    /// Speed work, a long run, heavy sets or limit climbing.
    let isHard: Bool

    static let speedRun = SessionPlan(discipline: .running, regions: [.legs], isHard: true)
    static let easyRun = SessionPlan(discipline: .running, regions: [.legs], isHard: false)
    static let heavyLegs = SessionPlan(discipline: .lifting, regions: [.legs, .core], isHard: true)
    /// Deadlifts and rows need the hands too.
    static let heavyPull = SessionPlan(discipline: .lifting, regions: [.pull, .grip], isHard: true)
    static let heavyPush = SessionPlan(discipline: .lifting, regions: [.push, .shoulders], isHard: true)
    static let limitBouldering = SessionPlan(discipline: .bouldering, regions: [.grip, .pull], isHard: true)
    static let hangboard = SessionPlan(discipline: .bouldering, regions: [.grip], isHard: true)
}

/// Where one sport is still tiring the next. It compares with the athlete's own hard days and suggests, never forbids.
struct Interference: Equatable, Sendable {
    let region: LoadRegion
    /// The session that causes it.
    let source: SessionLoad.ID
    let sourceDiscipline: Discipline
    let hoursAgo: Double
    /// Hours until the region has had two full days.
    let hoursToWait: Double

    static let window = 48.0
    static let required = 6

    /// The heaviest conflict in each region the plan needs. Empty for an easy session.
    static func check(_ plan: SessionPlan, after sessions: [SessionLoad], now: Date) -> [Interference] {
        guard plan.isHard else { return [] }
        let past = sessions.filter { $0.start <= now }
        return plan.regions.sorted { $0.rawValue < $1.rawValue }.compactMap { region in
            let loads = past.compactMap { session in session.regions[region].flatMap { $0 > 0 ? (session, $0) : nil } }
            // Without enough sessions there is no way to say what is hard for this athlete.
            guard loads.count >= required else { return nil }
            let sorted = loads.map(\.1).sorted()
            let hard = sorted[Int((Double(sorted.count - 1) * 0.6).rounded())]
            let recent = loads.filter { now.timeIntervalSince($0.0.start) / 3_600 < window && $0.1 >= hard }
            guard let (session, _) = recent.max(by: { $0.1 < $1.1 }) else { return nil }
            let hours = now.timeIntervalSince(session.start) / 3_600
            return Interference(region: region, source: session.id, sourceDiscipline: session.discipline, hoursAgo: hours, hoursToWait: window - hours)
        }
    }
}
