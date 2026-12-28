import Foundation

/// How the body took the last days, for the middle of the pentagon. Nobody can log it, and it is no medical assessment.
struct BodyResponse: Codable, Equatable, Sendable {
    enum Sign: String, Codable, CaseIterable, Sendable { case hrv, restingPulse, sleepingPulse, breathing }

    /// One word for a sign. The interface chooses which.
    enum Reading: String, Codable, Sendable { case low, normal, strong }

    struct Part: Codable, Equatable, Identifiable, Sendable {
        let sign: Sign
        /// The share of its dots to light, from 0 to 1. The person's own normal is 0.5, and more is always better.
        let position: Double
        let value: Double
        let usual: Double
        let source: DataSource
        let day: Date
        var id: Sign { sign }
        /// One usual distance away from normal, in either direction.
        var reading: Reading { position >= 0.75 ? .strong : position <= 0.25 ? .low : .normal }
    }

    /// A sign from a device that Atlas hasn't known for a week yet.
    struct Learning: Codable, Equatable, Identifiable, Sendable {
        let sign: Sign
        let source: DataSource
        let daysLeft: Int
        var id: Sign { sign }
    }

    /// One to three, in a fixed order.
    let parts: [Part]
    var learning: [Learning] = []
    var isSick = false

    /// All measurements together, for the sentence. The shares are a starting value from us, with no study behind them. Never draw this number.
    var level: Double {
        let shares = parts.map { part -> Double in
            switch part.sign { case .hrv: 0.5; case .restingPulse, .sleepingPulse: 0.3; case .breathing: 0.2 }
        }
        let total = shares.reduce(0, +)
        return total == 0 ? 0.5 : zip(parts, shares).map { $0.position * $1 }.reduce(0, +) / total
    }

    var lowest: Part? { parts.filter { $0.reading == .low }.min { $0.position < $1.position } }

    /// Compares one morning with the 28 days before it. Without a reading for that morning, the last one of the two days before is given as an old value.
    /// `sleepingPulse` is for watches that write no resting pulse. It has its own normal, so the two are never compared with each other.
    static func of(_ vitals: [DailyVital], sleepingPulse: DailyVital? = nil, on day: Date, excluding: Set<Date> = [], isSick: Bool = false, calendar: Calendar = .current) -> ViewState<BodyResponse> {
        func find(_ vital: Vital) -> DailyVital? { vitals.first { $0.vital == vital } }
        // The first one with a reading fills the place.
        let places: [[(DailyVital, Sign)]] = [
            [find(.hrvRMSSD).map { ($0, .hrv) }, find(.hrvSDNN).map { ($0, .hrv) }],
            [find(.restingHeartRate).map { ($0, .restingPulse) }, sleepingPulse.map { ($0, .sleepingPulse) }],
            [find(.respiratoryRate).map { ($0, .breathing) }],
        ].map { $0.compactMap(\.self) }
        let morning = calendar.startOfDay(for: day)
        func response(_ back: Int) -> (body: BodyResponse, day: Date) {
            let date = calendar.date(byAdding: .day, value: -back, to: morning) ?? morning
            return (at(date, places, excluding, isSick, calendar), date)
        }
        let now = response(0).body
        if !now.parts.isEmpty { return .ready(now) }
        for back in 1...2 {
            var old = response(back)
            guard !old.body.parts.isEmpty else { continue }
            old.body.learning = now.learning
            return .stale(old.body, lastUpdated: old.day)
        }
        let known = now.learning.map { Baseline.minimum - $0.daysLeft }.max()
            ?? places.joined().map { vital, _ in days(vital, before: morning.addingTimeInterval(1), excluding, calendar) }.max() ?? 0
        return known == 0 && now.learning.isEmpty || known >= Baseline.minimum ? .empty : .insufficientData(daysCollected: known, required: Baseline.minimum)
    }

    private static func at(_ day: Date, _ places: [[(DailyVital, Sign)]], _ excluding: Set<Date>, _ isSick: Bool, _ calendar: Calendar) -> BodyResponse {
        var parts: [Part] = [], learning: [Learning] = []
        for place in places {
            var unknown: [Learning] = []
            for (vital, sign) in place {
                guard let now = vital.days.last(where: { $0.day == day }), now.source == vital.primary else { continue }
                guard let usual = Baseline(vital, before: day, excluding: excluding, calendar: calendar) else {
                    unknown.append(Learning(sign: sign, source: now.source, daysLeft: max(1, Baseline.minimum - days(vital, before: day, excluding, calendar))))
                    continue
                }
                parts.append(Part(sign: sign, position: position(usual.score(now.value), sign), value: now.value, usual: usual.center, source: now.source, day: day))
                unknown = []
                break
            }
            learning += unknown.prefix(1)
        }
        return BodyResponse(parts: parts, learning: learning, isSick: isSick)
    }

    /// Days that count for a baseline, in the same four weeks it uses.
    private static func days(_ vital: DailyVital, before day: Date, _ excluding: Set<Date>, _ calendar: Calendar) -> Int {
        let start = calendar.date(byAdding: .day, value: -28, to: calendar.startOfDay(for: day)) ?? day
        return vital.days.filter { $0.day >= start && $0.day < day && $0.source == vital.primary && !excluding.contains($0.day) }.count
    }

    /// A quarter for each usual distance. A low pulse is good. Slow breathing says nothing good or bad, so it counts as normal.
    private static func position(_ score: Double, _ sign: Sign) -> Double {
        let better = switch sign { case .hrv: score; case .restingPulse, .sleepingPulse: -score; case .breathing: min(0, -score) }
        return min(max(0.5 + better / 4, 0), 1)
    }
}
