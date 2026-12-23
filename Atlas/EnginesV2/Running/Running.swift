import Foundation

/// Running fitness from a race or a time trial, with the equations of Daniels and Gilbert (1979).
struct VDOT: Equatable, Sendable {
    let value: Double

    /// Oxygen use at a speed in meters per minute.
    private static func cost(_ speed: Double) -> Double { -4.60 + 0.182258 * speed + 0.000104 * speed * speed }
    /// Share of the maximum that can be held for a number of minutes.
    private static func share(_ minutes: Double) -> Double {
        0.8 + 0.1894393 * exp(-0.012778 * minutes) + 0.2989558 * exp(-0.1932605 * minutes)
    }

    init(_ value: Double) { self.value = value }

    /// Nil outside 1.5 to 50 km or 3.5 minutes to 4 hours, where the equations weren't made to work.
    init?(meters: Double, seconds: Double) {
        guard (1_500...50_000).contains(meters), (210...14_400).contains(seconds) else { return nil }
        let minutes = seconds / 60
        let result = Self.cost(meters / minutes) / Self.share(minutes)
        guard (15...90).contains(result) else { return nil }
        value = result
    }

    /// The time for another distance at the same fitness.
    func seconds(meters: Double) -> Double {
        var low = meters / 500, high = meters / 50
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if Self.cost(meters / middle) / Self.share(middle) > value { low = middle } else { high = middle }
        }
        return (low + high) / 2 * 60
    }

    enum Effort: String, CaseIterable, Sendable { case easy, marathon, threshold, interval, repetition }

    /// Seconds for one kilometer, from the faster end to the slower.
    func pace(_ effort: Effort) -> ClosedRange<Double> {
        func perKm(_ share: Double) -> Double {
            let c = -4.60 - value * share
            let speed = (-0.182258 + (0.182258 * 0.182258 - 4 * 0.000104 * c).squareRoot()) / (2 * 0.000104)
            return 1_000 / speed * 60
        }
        // Shares coaches commonly use with these equations. They are a starting point.
        return switch effort {
        case .easy: perKm(0.74)...perKm(0.62)
        case .marathon: perKm(0.84)...perKm(0.75)
        case .threshold: perKm(0.88)...perKm(0.83)
        case .interval: perKm(1.0)...perKm(0.95)
        case .repetition: perKm(1.1)...perKm(1.05)
        }
    }
}

/// A run with what is known about it.
struct RunRecord: Equatable, Identifiable, Sendable {
    enum Source: String, Codable, Sendable { case race, timeTrial, gps, watch, treadmill, manual }
    let id: UUID
    let date: Date
    let meters: Double
    let seconds: Double
    var source: Source = .gps
    /// Measured by the course, a track or a watch. A typed distance isn't.
    var isMeasured: Bool { source != .manual }
    var isRace: Bool { source == .race || source == .timeTrial }
    var shoe: UUID?
}

/// What an athlete could run today, and at a race after the rest of the training. These are two separate numbers.
struct RacePrediction: Equatable, Sendable {
    let seconds: Double
    let low: Double
    let high: Double
    /// The run the prediction rests on.
    let basis: RunRecord
    let vdot: Double

    /// The best recent effort, where a race counts for longer than a normal run. Nil without a usable run.
    static func anchor(_ runs: [RunRecord], now: Date) -> (run: RunRecord, vdot: VDOT)? {
        runs.filter { $0.date <= now && $0.isMeasured && now.timeIntervalSince($0.date) < ($0.isRace ? 120 : 60) * 86_400 }
            .compactMap { run in VDOT(meters: run.meters, seconds: run.seconds).map { (run, $0) } }
            .max { $0.1.value < $1.1.value }
    }

    /// Fitness today. A longer race needs endurance that a short one can't show, so the range grows with the gap.
    static func today(meters: Double, runs: [RunRecord], now: Date) -> ViewState<RacePrediction> {
        guard let (run, vdot) = anchor(runs, now: now) else { return .empty }
        let longest = runs.filter { $0.date <= now && now.timeIntervalSince($0.date) < 60 * 86_400 }.map(\.meters).max() ?? 0
        let seconds = vdot.seconds(meters: meters)
        let stretch = max(0, log2(meters / run.meters))
        let below = 0.015 + (run.isRace ? 0 : 0.01), above = 0.02 + stretch * 0.02 + (longest < meters * 0.6 ? 0.03 : 0)
        let prediction = RacePrediction(seconds: seconds, low: seconds * (1 - below), high: seconds * (1 + above), basis: run, vdot: vdot.value)
        let confidence: Confidence = run.isRace && stretch < 1.2 && longest >= meters * 0.6 ? .high : stretch < 2.2 ? .medium : .low
        return .estimated(prediction, Estimate(confidence: confidence, method: "Daniels and Gilbert equations from your best recent run",
                                               low: prediction.low, high: prediction.high))
    }

    /// Race day after training and a taper. `weeklyGain` is the athlete's own change in VDOT per week when it is known.
    /// Gains level off, so at most twelve weeks count. A taper adds up to 3%, the usual size in studies of trained athletes.
    static func raceDay(from today: RacePrediction, meters: Double, race: Date, now: Date, weeklyGain: Double?) -> RacePrediction? {
        let weeks = race.timeIntervalSince(now) / 604_800
        guard weeks > 0, weeks < 40 else { return nil }
        let gain = min(max(weeklyGain ?? 0, -0.1), 0.25) * min(max(weeks - 2, 0), 12)
        let seconds = VDOT(today.vdot + gain).seconds(meters: meters)
        let taper = weeks >= 1 ? 0.01 : 0
        let spread = (today.high - today.low) / today.seconds / 2 + min(weeks, 16) * 0.002
        let middle = seconds * (1 - taper)
        return RacePrediction(seconds: middle, low: middle * (1 - spread), high: middle * (1 + spread), basis: today.basis, vdot: today.vdot + gain)
    }

    /// The change in VDOT per week from the athlete's own efforts over 12 weeks. Nil with fewer than three.
    static func weeklyGain(_ runs: [RunRecord], now: Date) -> Double? {
        let points = runs.filter { $0.date <= now && now.timeIntervalSince($0.date) < 84 * 86_400 && $0.isMeasured }
            .compactMap { run in VDOT(meters: run.meters, seconds: run.seconds).map { (week: run.date.timeIntervalSince(now) / 604_800, vdot: $0.value) } }
        // Only the best of each three weeks shows fitness. Easy runs would only show how easy they were.
        let best = Dictionary(grouping: points) { Int(($0.week / 3).rounded(.down)) }.values.compactMap { $0.max { $0.vdot < $1.vdot } }
        guard best.count >= 3 else { return nil }
        let n = Double(best.count), mx = best.map(\.week).reduce(0, +) / n, my = best.map(\.vdot).reduce(0, +) / n
        let sxx = best.map { ($0.week - mx) * ($0.week - mx) }.reduce(0, +)
        return sxx > 0 ? best.map { ($0.week - mx) * ($0.vdot - my) }.reduce(0, +) / sxx : nil
    }
}

/// Target times for each part of a race.
struct SplitPlan: Equatable, Sendable {
    struct Split: Equatable, Identifiable, Sendable {
        let index: Int
        let meters: Double
        let seconds: Double
        let elapsed: Double
        let grade: Double
        var id: Int { index }
    }

    let splits: [Split]
    var total: Double { splits.last?.elapsed ?? 0 }

    /// Energy to run a meter on a slope against the flat, from Minetti (2002). It holds between -45% and 45%.
    static func cost(grade: Double) -> Double {
        let i = min(max(grade, -0.45), 0.45)
        return (155.4 * pow(i, 5) - 30.4 * pow(i, 4) - 43.3 * pow(i, 3) + 46.3 * i * i + 19.5 * i + 3.6) / 3.6
    }

    /// The flat pace that costs as much as a pace on a slope. Runners save less on steep descents than the lab says,
    /// so the gain is limited to a tenth.
    static func flatPace(_ pace: Double, grade: Double) -> Double { pace / max(cost(grade: grade), 0.9) }

    /// `negative` is how much faster the second half is, such as 0.02. `grades` has one slope for each split.
    static func build(meters: Double, goal seconds: Double, every length: Double, negative: Double = 0, grades: [Double] = []) -> SplitPlan? {
        guard meters > 0, seconds > 0, length > 0, meters / length <= 500, abs(negative) <= 0.1 else { return nil }
        var parts: [Double] = Array(repeating: length, count: Int(meters / length))
        let rest = meters - Double(parts.count) * length
        if rest > 0.5 { parts.append(rest) }
        guard !parts.isEmpty else { return nil }
        var covered = 0.0
        // Pace moves evenly from slower to faster, so no single split has to jump.
        let weights = parts.enumerated().map { index, part -> Double in
            let middle = (covered + part / 2) / meters
            covered += part
            return part * (1 + negative * (0.5 - middle) * 2) * max(cost(grade: grades.indices.contains(index) ? grades[index] : 0), 0.9)
        }
        let scale = seconds / weights.reduce(0, +)
        var elapsed = 0.0
        return SplitPlan(splits: parts.indices.map { index in
            let time = weights[index] * scale
            elapsed += time
            return Split(index: index, meters: parts[index], seconds: time, elapsed: elapsed, grade: grades.indices.contains(index) ? grades[index] : 0)
        })
    }
}

enum Treadmill {
    /// Speed without a slope that takes as much oxygen, with the running equation of the American College of Sports Medicine.
    static func flatKph(kph: Double, grade: Double) -> Double? {
        guard kph > 0, (0...0.25).contains(grade) else { return nil }
        let speed = kph * 1_000 / 60
        return (0.2 * speed + 0.9 * speed * grade) / 0.2 * 60 / 1_000
    }

    static func flatPace(kph: Double, grade: Double) -> Double? { flatKph(kph: kph, grade: grade).flatMap(Units.pacePerKm(kph:)) }
}

/// How much slower to run in the heat. Published charts disagree, so this is always a range.
struct HeatPace: Equatable, Sendable {
    /// Shares of the pace, such as 0.02 for 2%.
    let low: Double
    let high: Double
    /// Very hot and humid. Better to run early, inside or easy.
    let isRisky: Bool
    var middle: Double { (low + high) / 2 }

    /// The low end adds 1% for each ten points of temperature and dew point above 130, from RunnersConnect.
    /// The high end is the dew point table from RunDida. Both are coaching charts and neither is a study result.
    static func adjust(celsius: Double, dewPoint: Double) -> HeatPace {
        let air = Units.fahrenheit(celsius: celsius), dew = Units.fahrenheit(celsius: min(dewPoint, celsius))
        let first = max(0, (air + dew - 130) / 1_000)
        let second: Double = switch dew {
        case ..<50: 0
        case ..<55: 0.005
        case ..<60: 0.015
        case ..<65: 0.03
        case ..<70: 0.05
        case ..<75: 0.08
        default: 0.12
        }
        return HeatPace(low: min(first, second), high: max(first, second), isRisky: air + dew > 180 || dew >= 75)
    }

    /// From relative humidity, with the Magnus formula.
    static func dewPoint(celsius: Double, humidity: Double) -> Double? {
        guard humidity > 0, humidity <= 100, celsius > -45, celsius < 60 else { return nil }
        let gamma = log(humidity / 100) + 17.625 * celsius / (243.04 + celsius)
        return 243.04 * gamma / (17.625 - gamma)
    }

    func slowed(_ pace: Double) -> ClosedRange<Double> { pace * (1 + low)...pace * (1 + high) }
}

struct Shoe: Codable, Equatable, Identifiable, Sendable {
    enum Use: String, Codable, CaseIterable, Sendable { case daily, speed, race, trail, recovery }
    var id = UUID()
    var name: String
    var use: Use
    /// Distance before Atlas counted it.
    var startKm: Double = 0
    /// Most advice says 480 to 800 km. The athlete sets their own.
    var limitKm: Double = 650
    var price: Double?
    var retiredOn: Date?

    struct Wear: Equatable, Sendable {
        let km: Double
        let share: Double
        let costPerKm: Double?
        let runs: Int
        let lastUsed: Date?
        let needsLook: Bool
    }

    func wear(_ runs: [RunRecord]) -> Wear {
        let own = runs.filter { $0.shoe == id }
        let km = startKm + own.map(\.meters).reduce(0, +) / 1_000
        return Wear(km: km, share: limitKm > 0 ? km / limitKm : 0, costPerKm: price.flatMap { km >= 1 ? $0 / km : nil }, runs: own.count,
                    lastUsed: own.map(\.date).max(), needsLook: limitKm > 0 && km >= limitKm * 0.9)
    }

    /// The pair for the kind of run that has rested longest. Rotating pairs came with fewer injuries in one study of runners.
    static func pick(for use: Use, from shoes: [Shoe], runs: [RunRecord]) -> Shoe? {
        let open = shoes.filter { $0.retiredOn == nil }
        let fitting = open.filter { $0.use == use }
        return (fitting.isEmpty ? open.filter { $0.use == .daily } : fitting)
            .min { ($0.wear(runs).lastUsed ?? .distantPast) < ($1.wear(runs).lastUsed ?? .distantPast) }
    }
}

/// Reminders to drink and eat on a long run or ride.
struct FuelSchedule: Codable, Equatable, Sendable {
    enum Every: Codable, Equatable, Sendable { case minutes(Int), meters(Double) }
    struct Reminder: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case gel, drink, salt }
        let kind: Kind
        let every: Every
        var grams: Double?
    }

    var reminders: [Reminder]

    /// What came due between two moments. After a pause or lost GPS each reminder comes once, not once for every one missed.
    func due(from old: (seconds: Double, meters: Double), to new: (seconds: Double, meters: Double)) -> [Reminder] {
        reminders.filter { reminder in
            switch reminder.every {
            case .minutes(let minutes): minutes > 0 && Int(new.seconds / 60) / minutes > Int(old.seconds / 60) / minutes
            case .meters(let meters): meters > 0 && Int(new.meters / meters) > Int(old.meters / meters)
            }
        }
    }

    /// Grams of carbohydrate an hour that the plan gives at a speed in meters per second.
    func carbsPerHour(speed: Double) -> Double {
        reminders.map { reminder in
            let times: Double = switch reminder.every {
            case .minutes(let minutes): minutes > 0 ? 60 / Double(minutes) : 0
            case .meters(let meters): meters > 0 ? speed * 3_600 / meters : 0
            }
            return times * (reminder.grams ?? 0)
        }.reduce(0, +)
    }
}

struct HeartZones: Equatable, Sendable {
    /// Lower limits of five zones, and the maximum.
    let limits: [Int]
    /// The maximum came from a formula and not from the athlete.
    let isEstimate: Bool

    /// Tenths of the heart rate reserve when the resting rate is known, otherwise of the maximum.
    /// Without a measured maximum it uses 208 - 0.7 × age (Tanaka 2001), which is off by about ten beats for many people.
    init?(maximum: Int?, resting: Int?, age: Int?) {
        guard let top = maximum.map(Double.init) ?? age.map({ 208 - 0.7 * Double($0) }), (120...230).contains(top) else { return nil }
        let rest = resting.map(Double.init).flatMap { (25...110).contains($0) ? $0 : nil }
        limits = [0.5, 0.6, 0.7, 0.8, 0.9, 1].map { Int(((rest ?? 0) + $0 * (top - (rest ?? 0))).rounded()) }
        isEstimate = maximum == nil
    }

    /// From 1 to 5. Zero below the first zone.
    func zone(_ heartRate: Int) -> Int { min(5, limits.lastIndex { heartRate >= $0 }.map { $0 + 1 } ?? 0) }

    /// Seconds in each zone. Long gaps between samples count for ten seconds at most, so a lost strap isn't filled in.
    func seconds(_ samples: [(seconds: Double, heartRate: Int)]) -> [Int: Double] {
        zip(samples, samples.dropFirst()).reduce(into: [:]) { result, pair in
            result[zone(pair.0.heartRate), default: 0] += min(10, max(0, pair.1.seconds - pair.0.seconds))
        }
    }
}

/// Heart rate along a session, with the seconds and meters since its start.
enum EffortTrace {
    typealias Sample = (seconds: Double, meters: Double, heartRate: Double)

    /// The distance comes in stretches of a few seconds. Inside one it grows evenly. Without distance the meters stay at zero.
    static func build(from start: Date, beats: [(date: Date, rate: Double)], stretches: [(time: DateInterval, meters: Double)]) -> [Sample] {
        let stretches = stretches.sorted { $0.time.start < $1.time.start }
        var done = 0.0, next = 0
        return beats.filter { $0.date >= start }.sorted { $0.date < $1.date }.map { beat in
            while next < stretches.count, stretches[next].time.end <= beat.date { done += stretches[next].meters; next += 1 }
            var meters = done
            if next < stretches.count, stretches[next].time.start < beat.date, stretches[next].time.duration > 0 {
                meters += stretches[next].meters * beat.date.timeIntervalSince(stretches[next].time.start) / stretches[next].time.duration
            }
            return (beat.date.timeIntervalSince(start), meters, beat.rate)
        }
    }
}

/// How far heart rate drifts away from speed in a steady run. Under 5% usually means the effort was easy enough.
enum Decoupling {
    /// The first ten minutes are the warm-up. Nil under 40 minutes.
    static func percent(_ samples: [EffortTrace.Sample]) -> Double? {
        let used = samples.filter { $0.seconds >= 600 && $0.heartRate > 60 }.sorted { $0.seconds < $1.seconds }
        guard let first = used.first, let last = used.last, last.seconds - first.seconds >= 1_800 else { return nil }
        let middle = (first.seconds + last.seconds) / 2
        func efficiency(_ half: [EffortTrace.Sample]) -> Double? {
            guard half.count > 10, let a = half.first, let b = half.last, b.seconds > a.seconds, b.meters > a.meters else { return nil }
            return (b.meters - a.meters) / (b.seconds - a.seconds) / (half.map(\.heartRate).reduce(0, +) / Double(half.count))
        }
        guard let one = efficiency(used.filter { $0.seconds <= middle }), let two = efficiency(used.filter { $0.seconds > middle }) else { return nil }
        return (one - two) / one * 100
    }
}

/// Laps on a track, where every lane has its own length.
enum Track {
    /// Meters for one lap. Lanes are 1.22 m wide and measured 20 cm from the line, so each adds 2π × 1.22.
    static func lap(lane: Int) -> Double { 400 + 2 * .pi * 1.22 * Double(max(1, lane) - 1) }

    /// Times between lap presses, with the pace for one kilometer.
    static func laps(_ presses: [Date], lane: Int) -> [(seconds: Double, pace: Double)] {
        zip(presses, presses.dropFirst()).map { start, end in
            let seconds = max(0, end.timeIntervalSince(start))
            return (seconds, seconds / lap(lane: lane) * 1_000)
        }
    }
}

/// Steps a minute and meters a step of a run. It needs steps from a watch or phone.
struct RunForm: Equatable, Sendable {
    let cadence: Double
    let stride: Double

    /// Nil when the numbers can't belong to a run, such as steps that are missing for half of it.
    static func of(steps: Double, meters: Double, seconds: Double) -> RunForm? {
        guard steps > 0, meters > 0, seconds > 0 else { return nil }
        let cadence = steps / (seconds / 60)
        return (120...240).contains(cadence) ? RunForm(cadence: cadence, stride: meters / steps) : nil
    }
}
