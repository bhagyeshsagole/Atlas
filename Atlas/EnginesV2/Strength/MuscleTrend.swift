import Foundation

/// A line through the logarithm of a lift's estimated maximum, one point for each session.
struct StrengthFit: Equatable, Sendable {
    /// Change of the logarithm in a week.
    let slope: Double
    /// Variance of the slope if every day were independent of the last one.
    let variance: Double
    let freedom: Double
    let sessions: Int
    /// How much one session tells about the next, as sums over the leftovers of this line.
    let carried: (Double, Double)

    static func == (one: Self, other: Self) -> Bool { one.slope == other.slope && one.variance == other.variance && one.sessions == other.sessions }

    /// Nil below three sessions, or when they are all from one day. `week` counts from any start.
    init?(_ points: [(week: Double, kg: Double)]) {
        let count = Double(points.count)
        guard points.count >= 3, points.allSatisfy({ $0.kg > 0 }) else { return nil }
        let x = points.map(\.week), y = points.map { log($0.kg) }
        let middleX = x.reduce(0, +) / count, middleY = y.reduce(0, +) / count
        let spread = x.map { ($0 - middleX) * ($0 - middleX) }.reduce(0, +)
        guard spread > 0.01 else { return nil }
        slope = zip(x, y).map { ($0 - middleX) * ($1 - middleY) }.reduce(0, +) / spread
        let rate = slope
        let left = zip(x, y).map { $1 - middleY - rate * ($0 - middleX) }
        freedom = count - 2
        // Weights come in steps, so a few equal sessions look more exact than any body is. One percent is the least a day differs by.
        let daily = max(left.map { $0 * $0 }.reduce(0, +) / freedom, 0.0001)
        variance = daily / spread
        sessions = points.count
        carried = (zip(left, left.dropFirst()).map { $0 * $1 }.reduce(0, +) / daily, left.map { $0 * $0 }.reduce(0, +) / daily)
    }

    /// The change in a week over several lifts, each with its share, and the 90% range around it.
    static func together(_ fits: [(fit: StrengthFit, share: Double)]) -> (slope: Double, range: ClosedRange<Double>)? {
        let all = fits.map(\.share).reduce(0, +)
        guard all > 0 else { return nil }
        let slope = fits.map { $0.fit.slope * $0.share / all }.reduce(0, +)
        let parts = fits.map { (value: $0.fit.variance * pow($0.share / all, 2), freedom: $0.fit.freedom) }
        let variance = parts.map(\.value).reduce(0, +)
        let freedom = variance * variance / parts.map { $0.value * $0.value / $0.freedom }.reduce(0, +)
        // Good and bad days come in spells, and a spell looks like a trend. The second part corrects for how low a short log puts this number.
        let sessions = Double(fits.map(\.fit.sessions).reduce(0, +)), whole = fits.map(\.fit.carried.1).reduce(0, +)
        let spell = min(max((whole > 0 ? fits.map(\.fit.carried.0).reduce(0, +) / whole : 0) + 2 * Double(fits.count) / sessions, 0), 0.6)
        let reach = StudentT.point95(freedom) * (variance * (1 + spell) / (1 - spell)).squareRoot()
        return (slope, slope - reach...slope + reach)
    }
}

enum StudentT {
    /// The point that a value stays under in 95% of cases. An expansion around the normal curve, within 0.4% from two degrees of freedom up.
    static func point95(_ freedom: Double) -> Double {
        let z = 1.6448536, n = max(freedom, 1), z3 = pow(z, 3), z5 = pow(z, 5), z7 = pow(z, 7)
        guard n >= 2 else { return 6.314 }
        return z + (z3 + z) / 4 / n + (5 * z5 + 16 * z3 + 3 * z) / 96 / (n * n) + (3 * z7 + 19 * z5 + 17 * z3 - 15 * z) / 384 / pow(n, 3)
    }
}

extension MuscleMark {
    /// The training that a trend looks back on.
    static let days = 112
    static let sessionsForMark = 3, sessionsForTrend = 10, daysForTrend = 56

    /// Every muscle that was trained in the last sixteen weeks, the most sets of this week first.
    /// It is about strength in the lifts of a muscle, and nothing here says that the muscle grew.
    static func all(_ log: StrengthLog, sets: [StrengthSet], movements: [UUID: Movement], names: [UUID: String], now: Date, calendar: Calendar = .current) -> [MuscleMark] {
        guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) else { return [] }
        let lifts = log.points.lifts
        // Working sets of each lift since the start, by its lead.
        var counts: [UUID: Double] = [:]
        for set in sets where set.kind.isWorking && set.date > start && set.date <= now { counts[lifts.lead(of: set.exercise), default: 0] += 1 }
        let week = MuscleWeek.shares(sets, movements: movements, now: now, calendar: calendar)

        struct Found { let lift: UUID, share: Double, points: [(id: UUID, date: Date, kg: Double)] }
        var muscles: [String: [Found]] = [:]
        for (lift, count) in counts {
            guard let movement = movements[lift] else { continue }
            // A long set says too little about a maximum.
            let points = (log.points[lift] ?? []).filter { $0.date > start && $0.date <= now && $0.confidence > .low }.compactMap { point in point.oneRepMax.map { (id: point.id, date: point.date, kg: $0) } }
            muscles[movement.primary, default: []].append(.init(lift: lift, share: count, points: points))
            for other in movement.secondary where other != movement.primary { muscles[other, default: []].append(.init(lift: lift, share: count / 2, points: points)) }
        }
        return muscles.map { muscle, found in
            let sorted = found.sorted { ($1.share, $0.lift.uuidString) < ($0.share, $1.lift.uuidString) }
            let sessions = Dictionary(found.flatMap(\.points).map { ($0.id, $0.date) }, uniquingKeysWith: { first, _ in first })
            let first = sessions.values.min(), last = sessions.values.max()
            var state = State.learning(sessionsLeft: sessionsForMark - sessions.count), change: Estimate?, percent: Double?
            var fits: [UUID: StrengthFit] = [:]
            if sessions.count >= sessionsForMark, let first, let last {
                state = .startingMark
                let span = last.timeIntervalSince(first) / 86_400 / 7
                for lift in sorted { fits[lift.lift] = StrengthFit(lift.points.map { ($0.date.timeIntervalSince(first) / 86_400 / 7, $0.kg) }) }
                let known = sorted.compactMap { lift in fits[lift.lift].map { (fit: $0, share: lift.share) } }
                if sessions.count >= sessionsForTrend, span * 7 >= Double(daysForTrend) - 0.5, let trend = StrengthFit.together(known) {
                    let low = exp(trend.range.lowerBound * span) - 1, high = exp(trend.range.upperBound * span) - 1
                    state = low > 0 ? .stronger : high < 0 ? .weaker : .tooClose
                    percent = exp(trend.slope * span) - 1
                    change = Estimate(confidence: sessions.count >= 20 ? .high : .medium, method: "Line through the estimated maximum of each session", low: low, high: high)
                }
            }
            var mark = MuscleMark(muscle: muscle, state: state, hardSets: week[muscle]?.sets ?? 0, rested: week[muscle]?.rested ?? 1, lifts: sorted.map { lift in
                let span = (lift.points.last?.date).flatMap { end in lift.points.first.map { end.timeIntervalSince($0.date) / 86_400 / 7 } } ?? 0
                return Lift(exercise: lift.lift, name: names[lift.lift] ?? "", sessions: lift.points.count, bestKg: lift.points.map(\.kg).max(),
                            change: lift.points.count >= 5 ? fits[lift.lift].map { exp($0.slope * span) - 1 } : nil)
            })
            (mark.change, mark.percent) = (change, percent)
            return mark
        }.sorted { ($1.hardSets, $0.muscle) < ($0.hardSets, $1.muscle) }
    }
}
