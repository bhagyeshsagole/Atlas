import Foundation

enum RacePriority: String, Codable, CaseIterable, Comparable, Sendable {
    case a, b, c
    static func < (x: Self, y: Self) -> Bool { x.rawValue < y.rawValue }
    /// Days of taper. Two weeks is what the evidence supports for a main race.
    var taperDays: Int { self == .a ? 14 : self == .b ? 6 : 0 }
}

enum RaceDistance: String, Codable, CaseIterable, Identifiable, Sendable {
    case sprint, olympic, half, full
    case run5k, run10k, runHalf, marathon
    case custom
    var id: Self { self }

    /// Swim, bike and run in meters.
    var legs: (swim: Double, bike: Double, run: Double)? {
        switch self {
        case .sprint: (750, 20_000, 5_000)
        case .olympic: (1_500, 40_000, 10_000)
        case .half: (1_900, 90_000, 21_097.5)
        case .full: (3_800, 180_000, 42_195)
        case .run5k: (0, 0, 5_000)
        case .run10k: (0, 0, 10_000)
        case .runHalf: (0, 0, 21_097.5)
        case .marathon: (0, 0, 42_195)
        case .custom: nil
        }
    }

    var isTriathlon: Bool { legs.map { $0.swim > 0 } ?? false }
}

struct RaceEvent: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var day: Date
    var distance: RaceDistance
    var priority: RacePriority
    var goalSeconds: Double?
    var resultSeconds: Double?
    /// The logged workout of the race.
    var workout: UUID?
    var place: String?
    var bib: String?
    var notes: String?
}

enum SeasonPhase: String, Codable, CaseIterable, Sendable { case base, build, peak, taper, race, recovery }

struct Season: Equatable, Sendable {
    let races: [RaceEvent]
    init(_ races: [RaceEvent]) { self.races = races.sorted { $0.day < $1.day } }

    func next(after now: Date, calendar: Calendar = .current) -> RaceEvent? {
        races.first { calendar.startOfDay(for: $0.day) >= calendar.startOfDay(for: now) }
    }

    /// Whole days, where a race today is zero.
    static func days(to race: RaceEvent, from now: Date, calendar: Calendar = .current) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: race.day)).day ?? 0
    }

    /// The phase follows the next main race. Smaller races only add their own short taper.
    /// Nil without a race in the next 40 weeks.
    func phase(on now: Date, calendar: Calendar = .current) -> SeasonPhase? {
        let today = calendar.startOfDay(for: now)
        if races.contains(where: { calendar.isDate($0.day, inSameDayAs: today) }) { return .race }
        // About one day of recovery for each hour of racing, and at least three.
        if let last = races.last(where: { $0.day < today && $0.priority != .c }) {
            let hours = (last.resultSeconds ?? last.goalSeconds ?? 0) / 3_600
            let rest = max(3, Int((hours * 1.5).rounded()) + (last.priority == .a ? 4 : 0))
            if -Self.days(to: last, from: today, calendar: calendar) <= rest { return .recovery }
        }
        let ahead = races.filter { $0.day > today }
        if ahead.contains(where: { Self.days(to: $0, from: today, calendar: calendar) <= $0.priority.taperDays }) { return .taper }
        guard let main = ahead.first(where: { $0.priority == .a }) ?? ahead.first else { return nil }
        return switch Self.days(to: main, from: today, calendar: calendar) {
        case ...28: .peak
        case ...84: .build
        case ...280: .base
        default: nil
        }
    }

    /// Share of normal volume during a taper, falling smoothly to half. Intensity and frequency stay.
    /// A review of 27 studies found the best results with two weeks and 41 to 60% less volume.
    func volume(on now: Date, calendar: Calendar = .current) -> Double {
        let ahead = races.map { ($0, Self.days(to: $0, from: now, calendar: calendar)) }.filter { $0.1 > 0 && $0.1 <= $0.0.priority.taperDays }
        return ahead.map { race, days in
            let floor = race.priority == .a ? 0.5 : 0.7
            let progress = 1 - Double(days) / Double(race.priority.taperDays)
            return max(floor, 1 - (1 - floor) * (1 - pow(1 - progress, 2)))
        }.min() ?? 1
    }
}

/// How a target time spreads over a triathlon.
struct TriathlonBudget: Codable, Equatable, Sendable {
    enum Part: String, Codable, CaseIterable, Identifiable, Sendable {
        case swim, t1, bike, t2, run
        var id: Self { self }
    }

    private(set) var seconds: [Part: Double]
    let distance: RaceDistance
    var total: Double { seconds.values.reduce(0, +) }

    init?(_ seconds: [Part: Double], distance: RaceDistance) {
        guard distance.isTriathlon, seconds.count == Part.allCases.count, seconds.values.allSatisfy({ $0 >= 0 }) else { return nil }
        self.seconds = seconds
        self.distance = distance
    }

    /// The first guess for a goal. Swim, bike and run take about 14, 50 and 34% on short courses, with less swim on long ones.
    init?(goal: Double, distance: RaceDistance) {
        guard goal > 0, distance.isTriathlon else { return nil }
        let shares: [Part: Double] = switch distance {
        case .sprint: [.swim: 0.17, .t1: 0.025, .bike: 0.47, .t2: 0.015, .run: 0.32]
        case .olympic: [.swim: 0.17, .t1: 0.02, .bike: 0.48, .t2: 0.01, .run: 0.32]
        case .half: [.swim: 0.11, .t1: 0.013, .bike: 0.51, .t2: 0.007, .run: 0.36]
        default: [.swim: 0.10, .t1: 0.01, .bike: 0.51, .t2: 0.01, .run: 0.37]
        }
        seconds = shares.mapValues { $0 * goal }
        self.distance = distance
    }

    /// Changes one part. With `keepTotal`, the parts that aren't locked share the difference by size. False when they can't.
    mutating func set(_ part: Part, to value: Double, keepTotal: Bool, locked: Set<Part> = []) -> Bool {
        guard value >= 0, let old = seconds[part] else { return false }
        guard keepTotal else { seconds[part] = value; return true }
        let open = Part.allCases.filter { $0 != part && !locked.contains($0) }
        let sum = open.compactMap { seconds[$0] }.reduce(0, +)
        guard sum > 0, sum - (value - old) >= 0 else { return false }
        let scale = (sum - (value - old)) / sum
        for other in open { seconds[other]? *= scale }
        seconds[part] = value
        return true
    }

    /// Seconds for 100 m, kilometers an hour, and seconds for a kilometer.
    var targets: (swim: Double, bike: Double, run: Double)? {
        guard let legs = distance.legs, let swim = seconds[.swim], let bike = seconds[.bike], let run = seconds[.run], bike > 0 else { return nil }
        return (swim / legs.swim * 100, legs.bike / bike * 3.6, run / legs.run * 1_000)
    }
}

/// Two or three sports without a break, with the transitions as they happened.
struct Brick: Codable, Equatable, Identifiable, Sendable {
    struct Leg: Codable, Equatable, Sendable {
        let discipline: Discipline
        let start: Date
        let end: Date
        let meters: Double?
        var workout: UUID?
        var seconds: Double { end.timeIntervalSince(start) }
        /// Seconds for one kilometer.
        var pace: Double? { meters.flatMap { $0 > 0 && seconds > 0 ? seconds / ($0 / 1_000) : nil } }
    }

    var id = UUID()
    private(set) var legs: [Leg]

    /// Nil when a leg starts before the last one ended, or after a gap that is too long to be a transition.
    init?(_ legs: [Leg], longestTransition: TimeInterval = 1_800) {
        let legs = legs.sorted { $0.start < $1.start }
        guard legs.count >= 2, legs.allSatisfy({ $0.seconds > 0 }),
              zip(legs, legs.dropFirst()).allSatisfy({ (0...longestTransition).contains($1.start.timeIntervalSince($0.end)) }) else { return nil }
        self.legs = legs
    }

    /// Seconds between the legs, in order. The first is T1 only when a swim comes first.
    var transitions: [Double] { zip(legs, legs.dropFirst()).map { $1.start.timeIntervalSince($0.end) } }
    var total: Double { (legs.last?.end).map { $0.timeIntervalSince(legs[0].start) } ?? 0 }

    /// The transition out of the swim and out of the bike. Nil when the brick doesn't have it.
    var t1: Double? { transition(.swimming) }
    var t2: Double? { transition(.cycling) }

    private func transition(_ from: Discipline) -> Double? {
        zip(legs, legs.dropFirst()).first { $0.0.discipline == from && $0.1.discipline == (from == .swimming ? .cycling : .running) }
            .map { $1.start.timeIntervalSince($0.end) }
    }

    /// How the first mile off the bike compared with the rest of the run. Positive is slower. Nil under two miles.
    static func firstMile(splits: [(meters: Double, seconds: Double)]) -> Double? {
        let mile = Units.kmPerMile * 1_000
        let total = splits.map(\.meters).reduce(0, +)
        guard total >= mile * 2, splits.allSatisfy({ $0.meters > 0 && $0.seconds > 0 }) else { return nil }
        var left = mile, first = 0.0
        for split in splits where left > 0 {
            let used = min(left, split.meters)
            first += split.seconds * used / split.meters
            left -= used
        }
        let rest = (splits.map(\.seconds).reduce(0, +) - first) / (total - mile)
        return (first / mile) / rest - 1
    }
}

/// What to eat and drink in a race. Every number is a plan the athlete tried in training, or a common range to start from.
struct RaceFuelPlan: Codable, Equatable, Sendable {
    struct Leg: Codable, Equatable, Identifiable, Sendable {
        var part: TriathlonBudget.Part
        var minutes: Double
        /// Per hour.
        var carbs: Double
        var fluidMl: Double
        var sodiumMg: Double
        var caffeineMg: Double = 0
        var id: TriathlonBudget.Part { part }
    }

    enum Flag: Equatable, Sendable {
        /// More than 60 g an hour works only with glucose and fructose together, and needs practice.
        case needsMixedCarbs(TriathlonBudget.Part)
        /// More than 90 g an hour is above what most studies tested.
        case highCarbs(TriathlonBudget.Part)
        /// The gut takes less while running.
        case hardToDigestOnRun
        case muchCaffeine
        /// More than a liter an hour can be more than an athlete sweats.
        case muchFluid(TriathlonBudget.Part)
    }

    var legs: [Leg]
    var bodyweightKg: Double?

    static func start(for budget: TriathlonBudget) -> RaceFuelPlan {
        let long = budget.total > 2.5 * 3_600
        return RaceFuelPlan(legs: [.bike, .run].map { part in
            Leg(part: part, minutes: (budget.seconds[part] ?? 0) / 60, carbs: budget.total < 4_500 ? 0 : part == .bike ? (long ? 75 : 45) : (long ? 50 : 30),
                fluidMl: 500, sodiumMg: long ? 500 : 300)
        })
    }

    var totals: (carbs: Double, fluidMl: Double, sodiumMg: Double, caffeineMg: Double) {
        legs.reduce(into: (0, 0, 0, 0)) { sum, leg in
            sum.0 += leg.carbs * leg.minutes / 60
            sum.1 += leg.fluidMl * leg.minutes / 60
            sum.2 += leg.sodiumMg * leg.minutes / 60
            sum.3 += leg.caffeineMg
        }
    }

    var flags: [Flag] {
        var found: [Flag] = []
        for leg in legs {
            if leg.carbs > 90 { found.append(.highCarbs(leg.part)) } else if leg.carbs > 60 { found.append(.needsMixedCarbs(leg.part)) }
            if leg.fluidMl > 1_000 { found.append(.muchFluid(leg.part)) }
        }
        if let run = legs.first(where: { $0.part == .run }), run.carbs > 60 { found.append(.hardToDigestOnRun) }
        let caffeine = totals.caffeineMg
        if caffeine > 400 || (bodyweightKg.map { caffeine > $0 * 6 } ?? false) { found.append(.muchCaffeine) }
        return found
    }
}

/// Two lists that never share a tick: what to pack the night before and what to do in the morning.
struct RaceChecklist: Codable, Equatable, Identifiable, Sendable {
    enum Stage: String, Codable, CaseIterable, Sendable { case nightBefore, raceMorning }

    struct Item: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var title: String
        var stage: Stage
        /// Stays at the top until it is done, such as a timing chip.
        var isPinned = false
        private(set) var doneAt: Date?

        mutating func mark(_ done: Bool, at now: Date) { doneAt = done ? now : nil }
    }

    var id = UUID()
    var race: UUID?
    private(set) var items: [Item]
    /// Names of files on this device, such as an athlete guide or a parking pass. They are never uploaded.
    var attachments: [String] = []

    init(items: [Item], race: UUID? = nil) {
        self.items = items
        self.race = race
    }

    /// Pinned and open items first.
    func list(_ stage: Stage) -> [Item] {
        items.enumerated().filter { $0.element.stage == stage }.sorted { a, b in
            func rank(_ item: Item) -> Int { item.doneAt != nil ? 2 : item.isPinned ? 0 : 1 }
            return (rank(a.element), a.offset) < (rank(b.element), b.offset)
        }.map(\.element)
    }

    func progress(_ stage: Stage) -> (done: Int, all: Int) {
        let own = items.filter { $0.stage == stage }
        return (own.count { $0.doneAt != nil }, own.count)
    }

    /// Changes one item in one stage. An item with the same name in the other stage stays as it was.
    mutating func mark(_ id: UUID, done: Bool, at now: Date) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].mark(done, at: now)
    }

    mutating func add(_ title: String, to stage: Stage, pinned: Bool = false) { items.append(Item(title: title, stage: stage, isPinned: pinned)) }
    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    /// Starts one stage over, for the next race.
    mutating func reset(_ stage: Stage, at now: Date) { for index in items.indices where items[index].stage == stage { items[index].mark(false, at: now) } }

    static func template(_ distance: RaceDistance, race: UUID? = nil) -> RaceChecklist {
        var night = ["Pack race clothes", "Charge watch and phone", "Print or save the start number", "Check the start time and route"]
        var morning = ["Eat breakfast", "Put on the timing chip", "Warm up"]
        var pinned: Set = ["Put on the timing chip"]
        if distance.isTriathlon {
            night += ["Pack goggles and swim cap", "Pack wetsuit", "Check tires and brakes", "Pack helmet and bike shoes", "Pack run shoes"]
            morning += ["Pump up tires", "Set up transition", "Fill bottles", "Put on wetsuit"]
            pinned.insert("Set up transition")
        }
        if [.half, .full, .runHalf, .marathon].contains(distance) {
            night += ["Pack gels and salt"]
            morning += ["Put gels where you can reach them"]
        }
        if distance == .half || distance == .full { night += ["Pack a spare tube and pump"] }
        return RaceChecklist(items: night.map { Item(title: $0, stage: .nightBefore) }
            + morning.map { Item(title: $0, stage: .raceMorning, isPinned: pinned.contains($0)) }, race: race)
    }
}

/// Gear that wears out, such as a chain, a tire or a wetsuit.
struct GearItem: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Sendable { case bike, chain, tire, cassette, brakePads, wetsuit, goggles, paddles, other }
    struct Service: Codable, Equatable, Sendable {
        let date: Date
        let atKm: Double
        var note: String?
    }

    var id = UUID()
    var name: String
    var kind: Kind
    var km: Double = 0
    /// Look at it again after this distance or this many days.
    var everyKm: Double?
    var everyDays: Int?
    var services: [Service] = []
    var addedOn: Date
    /// What the athlete wants to remember, such as tire pressures front and back.
    var note: String?

    /// Share of the interval that has passed. Nil without an interval.
    func due(now: Date) -> Double? {
        let last = services.max { $0.date < $1.date }
        let distance = everyKm.flatMap { $0 > 0 ? (km - (last?.atKm ?? 0)) / $0 : nil }
        let time = everyDays.flatMap { $0 > 0 ? now.timeIntervalSince(last?.date ?? addedOn) / 86_400 / Double($0) : nil }
        return [distance, time].compactMap { $0 }.max()
    }

    mutating func serviced(at now: Date, note: String? = nil) { services.append(Service(date: now, atKm: km, note: note)) }
}
