import Foundation

/// The pool. Times from one course are never compared with another.
enum Course: String, Codable, CaseIterable, Identifiable, Sendable {
    case scy, scm, lcm
    var id: Self { self }
    var length: Double { self == .scy ? 25 : self == .scm ? 25 : 50 }
    var isYards: Bool { self == .scy }
    var metersPerLength: Double { isYards ? Units.meters(yards: 25) : length }

    /// A rough time in another course. A 25-yard pool has more turns, and turns are fast. Hy-Tek's standard factors are
    /// 1.11 from yards to meters and 2% between short and long course. Real differences depend on the swimmer.
    func convert(_ seconds: Double, to other: Course) -> ViewState<Double> {
        if self == other { return .ready(seconds) }
        func toMeters(_ course: Course) -> Double { course == .scy ? 1.11 : course == .scm ? 1 : 1 / 1.02 }
        return .estimated(seconds * toMeters(self) / toMeters(other), Estimate(confidence: .low, method: "Standard course factors, 1.11 and 2%"))
    }
}

/// Critical swim speed, close to the pace a swimmer can hold for about half an hour.
struct SwimTest: Codable, Equatable, Identifiable, Sendable {
    enum Problem: Error, Equatable, Sendable {
        /// The two swims were in different pools.
        case mixedCourses
        /// The long swim must be longer and slower than the short one.
        case impossible
    }

    struct Effort: Codable, Equatable, Sendable {
        let distance: Double
        let seconds: Double
        let course: Course
    }

    var id = UUID()
    let date: Date
    let long: Effort
    let short: Effort
    var notes: String?
    var courseUsed: Course { long.course }

    /// Usually 400 and 200. Any two distances work when the longer one is at least half as long again.
    init(date: Date, long: Effort, short: Effort, notes: String? = nil) throws {
        guard long.course == short.course else { throw Problem.mixedCourses }
        guard short.distance >= 50, long.distance >= short.distance * 1.5, short.seconds > 0,
              long.seconds / long.distance > short.seconds / short.distance else { throw Problem.impossible }
        self.date = date
        self.long = long
        self.short = short
        self.notes = notes
    }

    /// Seconds for 100 yards or meters, in the course of the test.
    var pace: Double { (long.seconds - short.seconds) / (long.distance - short.distance) * 100 }

    /// Coaches repeat the test every four to eight weeks.
    static let retestWeeks = 6
    func retest(calendar: Calendar = .current) -> Date { calendar.date(byAdding: .day, value: Self.retestWeeks * 7, to: date) ?? date }

    struct Zone: Equatable, Identifiable, Sendable {
        let id: Int
        /// Seconds for 100, faster first. The first zone has no slow limit and the last has no fast one.
        let fastest: Double?
        let slowest: Double?
    }

    /// Five zones as seconds around the test pace. Coaches set these by feel, and other systems differ a little.
    var zones: [Zone] {
        [Zone(id: 1, fastest: pace + 10, slowest: nil), Zone(id: 2, fastest: pace + 5, slowest: pace + 10),
         Zone(id: 3, fastest: pace + 1, slowest: pace + 5), Zone(id: 4, fastest: pace - 2, slowest: pace + 1),
         Zone(id: 5, fastest: nil, slowest: pace - 2)]
    }

    /// Tests that can share a chart.
    static func history(_ tests: [SwimTest], course: Course) -> [SwimTest] { tests.filter { $0.courseUsed == course }.sorted { $0.date < $1.date } }
}

/// A set such as 10 × 100 on 1:45.
struct SendOff: Equatable, Sendable {
    let reps: Int
    let distance: Double
    /// Time for each swim.
    let swim: Double
    /// Leave again after this many seconds. Always a multiple of five, as on a pool clock.
    let interval: Double
    var rest: Double { interval - swim }
    var total: Double { Double(reps) * interval }

    static func plan(reps: Int, distance: Double, pace: Double, minimumRest: Double) -> SendOff? {
        guard (1...100).contains(reps), distance > 0, pace > 0, minimumRest >= 0 else { return nil }
        let swim = pace * distance / 100
        return SendOff(reps: reps, distance: distance, swim: swim, interval: ((swim + minimumRest) / 5 - 0.0001).rounded(.up) * 5)
    }

    /// Seconds until the next start, from the clock, so nothing drifts.
    func next(startedAt: Date, now: Date) -> (rep: Int, seconds: Int)? {
        let elapsed = now.timeIntervalSince(startedAt)
        guard elapsed >= 0, elapsed < total else { return nil }
        let done = Int(elapsed / interval)
        return (done + 1, Int((Double(done + 1) * interval - elapsed).rounded(.up)))
    }
}

struct SwimLength: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case free, back, breast, fly, drill, kick
        /// Drill and kick lengths have no normal stroke, so they would spoil the average.
        var countsForStroke: Bool { self != .drill && self != .kick }
    }
    var kind: Kind
    var seconds: Double
    /// Arm strokes, counted the way the watch counts them.
    var strokes: Int
}

struct StrokeReport: Equatable, Sendable {
    let swolf: Double
    let metersPerStroke: Double
    let strokesPerMinute: Double
    let lengths: Int
    let excluded: Int

    /// Seconds plus strokes for one length. Only useful against the same swimmer in the same pool with the same stroke.
    static func of(_ lengths: [SwimLength], stroke: SwimLength.Kind, course: Course) -> StrokeReport? {
        guard stroke.countsForStroke else { return nil }
        let used = lengths.filter { $0.kind == stroke && $0.strokes > 0 && $0.seconds > 0 }
        guard !used.isEmpty else { return nil }
        let strokes = Double(used.map(\.strokes).reduce(0, +)), seconds = used.map(\.seconds).reduce(0, +), n = Double(used.count)
        return StrokeReport(swolf: (strokes + seconds) / n, metersPerStroke: course.metersPerLength * n / strokes,
                            strokesPerMinute: strokes / seconds * 60, lengths: used.count, excluded: lengths.count - used.count)
    }
}

/// A swim outside a pool, with what the athlete noted.
struct OpenWaterSwim: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var date: Date
    var place: String?
    var celsius: Double?
    var wetsuit: Bool?
    var conditions: String?
    var plannedMeters: Double?
    var swumMeters: Double?

    /// Extra distance from swimming off the line, such as 0.08 for 8%.
    var drift: Double? {
        guard let plannedMeters, let swumMeters, plannedMeters > 0, swumMeters > 0 else { return nil }
        return swumMeters / plannedMeters - 1
    }
}
