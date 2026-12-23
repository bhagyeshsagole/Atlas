import Foundation

/// Compares a total with something real. Every figure has a source, and a total too small to compare returns nothing.
struct Comparison: Equatable, Sendable {
    enum Measure: String, Codable, Sendable { case kilograms, meters, climbed }

    struct Landmark: Equatable, Identifiable, Sendable {
        let id: String
        let name: String
        let plural: String
        let measure: Measure
        /// Kilograms or meters.
        let amount: Double
        let source: String
    }

    let landmark: Landmark
    let count: Double

    static let landmarks: [Landmark] = [
        Landmark(id: "grizzly", name: "coastal grizzly bear", plural: "coastal grizzly bears", measure: .kilograms, amount: 389, source: "https://en.wikipedia.org/wiki/Grizzly_bear"),
        Landmark(id: "piano", name: "concert grand piano", plural: "concert grand pianos", measure: .kilograms, amount: 480, source: "https://steinway.co.uk/?p=1831"),
        Landmark(id: "elephant", name: "African bush elephant", plural: "African bush elephants", measure: .kilograms, amount: 6_000, source: "https://en.wikipedia.org/wiki/African_bush_elephant"),
        Landmark(id: "bus", name: "40-foot city bus", plural: "40-foot city buses", measure: .kilograms, amount: 13_000, source: "https://www.apta.com/wp-content/uploads/Resources/resources/reportsandpublications/Documents/An-Analysis-of-Transit-Bus-Axle-Weight-Issues-TCRP-J11-T20.pdf"),
        Landmark(id: "whale", name: "large blue whale", plural: "large blue whales", measure: .kilograms, amount: 190_000, source: "https://en.wikipedia.org/wiki/Blue_whale"),
        Landmark(id: "eiffel", name: "Eiffel Tower", plural: "Eiffel Towers", measure: .climbed, amount: 330, source: "https://en.wikipedia.org/wiki/Eiffel_Tower"),
        Landmark(id: "empire", name: "Empire State Building", plural: "Empire State Buildings", measure: .climbed, amount: 443.2, source: "https://en.wikipedia.org/wiki/Empire_State_Building"),
        Landmark(id: "elcap", name: "face of El Capitan", plural: "faces of El Capitan", measure: .climbed, amount: 914, source: "https://en.wikipedia.org/wiki/El_Capitan"),
        Landmark(id: "everest", name: "Mount Everest", plural: "Mount Everests", measure: .climbed, amount: 8_848.86, source: "https://en.wikipedia.org/wiki/Mount_Everest"),
        Landmark(id: "alcatraz", name: "swim from Alcatraz", plural: "swims from Alcatraz", measure: .meters, amount: 2_414, source: "https://www.swimtrek.com/packages/alcatraz/trip_notes"),
        Landmark(id: "channel", name: "English Channel at its narrowest", plural: "English Channels at the narrowest point", measure: .meters, amount: 34_000, source: "https://en.wikipedia.org/wiki/English_Channel"),
        Landmark(id: "marathon", name: "marathon", plural: "marathons", measure: .meters, amount: 42_195, source: "https://en.wikipedia.org/wiki/Marathon"),
    ]

    /// The largest thing that fits at least once and at most a hundred times.
    static func of(_ amount: Double, _ measure: Measure, swimming: Bool = false) -> Comparison? {
        guard amount.isFinite, amount > 0 else { return nil }
        return landmarks.filter { $0.measure == measure && (measure != .meters || ["alcatraz", "channel"].contains($0.id) == swimming) }
            .map { Comparison(landmark: $0, count: amount / $0.amount) }.filter { $0.count >= 1 && $0.count <= 100 }.min { $0.count < $1.count }
    }
}

/// One finished session with the numbers that a summary needs. Nil always means unknown.
struct SessionFacts: Equatable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let discipline: Discipline
    let minutes: Double
    var volumeKg: Double?
    var sets: Int?
    var meters: Double?
    var climbedMeters: Double?
    var sends: Int?
    var records = 0
    var song: String?
}

/// A look back over a week, month, season or year.
struct Wrapped: Equatable, Sendable {
    struct Sport: Equatable, Identifiable, Sendable {
        let discipline: Discipline
        let sessions: Int
        let hours: Double
        var id: Discipline { discipline }
    }

    let period: DateInterval
    let sessions: Int
    let hours: Double
    let days: Int
    /// Most hours first.
    let sports: [Sport]
    let volumeKg: Double?
    let meters: [Discipline: Double]
    let climbedMeters: Double?
    let sends: Int?
    let records: Int
    let longest: SessionFacts?
    let bestWeek: (start: Date, hours: Double)?
    let usualHour: Int?
    let topSong: String?
    let comparisons: [Comparison]
    /// Change in hours against the period of the same length before it. Nil when that one was empty.
    let change: Double?

    /// `.empty` without a session, so nothing is divided by zero and no slide shows a zero.
    static func build(_ facts: [SessionFacts], period: DateInterval, calendar: Calendar = .current) -> ViewState<Wrapped> {
        let inside = facts.filter { $0.date >= period.start && $0.date < period.end && $0.minutes > 0 }
        guard !inside.isEmpty else { return .empty }
        func sum(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) }
        let hours = inside.map(\.minutes).reduce(0, +) / 60
        let sports = Dictionary(grouping: inside, by: \.discipline).map { Sport(discipline: $0, sessions: $1.count, hours: $1.map(\.minutes).reduce(0, +) / 60) }
            .sorted { ($1.hours, $0.discipline.rawValue) < ($0.hours, $1.discipline.rawValue) }
        let meters = Dictionary(grouping: inside.filter { $0.meters != nil }, by: \.discipline).mapValues { $0.compactMap(\.meters).reduce(0, +) }
        let climbed = sum(inside.compactMap(\.climbedMeters)), volume = sum(inside.compactMap(\.volumeKg))
        let weeks = Dictionary(grouping: inside) { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start ?? $0.date }
            .mapValues { $0.map(\.minutes).reduce(0, +) / 60 }
        let best = weeks.max { ($0.value, $1.key) < ($1.value, $0.key) }
        let hoursOfDay = Dictionary(grouping: inside) { calendar.component(.hour, from: $0.date) }.mapValues(\.count)
        let songs = Dictionary(grouping: inside.compactMap(\.song).filter { !$0.isEmpty }) { $0 }.mapValues(\.count)
        let before = facts.filter { $0.date >= period.start.addingTimeInterval(-period.duration) && $0.date < period.start }.map(\.minutes).reduce(0, +) / 60
        let comparisons = [volume.flatMap { Comparison.of($0, .kilograms) }, climbed.flatMap { Comparison.of($0, .climbed) },
                           meters[.swimming].flatMap { Comparison.of($0, .meters, swimming: true) }, meters[.running].flatMap { Comparison.of($0, .meters) }].compactMap { $0 }
        return .ready(Wrapped(period: period, sessions: inside.count, hours: hours, days: Set(inside.map { calendar.startOfDay(for: $0.date) }).count,
                              sports: sports, volumeKg: volume, meters: meters, climbedMeters: climbed,
                              sends: inside.contains { $0.sends != nil } ? inside.compactMap(\.sends).reduce(0, +) : nil,
                              records: inside.map(\.records).reduce(0, +), longest: inside.max { $0.minutes < $1.minutes },
                              bestWeek: best.map { ($0.key, $0.value) }, usualHour: hoursOfDay.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key,
                              topSong: songs.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key, comparisons: comparisons,
                              change: before > 0 ? hours / before - 1 : nil))
    }

    static func == (a: Self, b: Self) -> Bool {
        a.period == b.period && a.sessions == b.sessions && a.hours == b.hours && a.sports == b.sports && a.volumeKg == b.volumeKg && a.records == b.records
    }
}

/// A playful name for how someone trained in the last eight weeks. It follows fixed rules and changes with the training.
enum Archetype: String, CaseIterable, Sendable {
    case powerhouse, wallDweller, roadRunner, waterborne, tripleThreat, hybrid, allRounder, earlyBird, nightOwl

    /// Nil under eight sessions, which say too little.
    static func of(_ facts: [SessionFacts], now: Date, calendar: Calendar = .current) -> Archetype? {
        let recent = facts.filter { $0.date <= now && now.timeIntervalSince($0.date) < 56 * 86_400 && $0.minutes > 0 }
        guard recent.count >= 8 else { return nil }
        let total = recent.map(\.minutes).reduce(0, +)
        func share(_ sports: Discipline...) -> Double { recent.filter { sports.contains($0.discipline) }.map(\.minutes).reduce(0, +) / total }
        let climb = share(.bouldering, .ropeClimbing), run = share(.running), swim = share(.swimming), bike = share(.cycling), lift = share(.lifting)
        if swim >= 0.1, bike >= 0.1, run >= 0.1 { return .tripleThreat }
        if lift >= 0.7 { return .powerhouse }
        if climb >= 0.6 { return .wallDweller }
        if run >= 0.7 { return .roadRunner }
        if swim >= 0.6 { return .waterborne }
        if lift >= 0.25, run + climb + swim + bike >= 0.25, [run, climb, swim, bike].filter({ $0 >= 0.1 }).count == 1 { return .hybrid }
        let hours = recent.map { calendar.component(.hour, from: $0.date) }
        if Double(hours.count { $0 < 8 }) >= Double(hours.count) * 0.6 { return .earlyBird }
        if Double(hours.count { $0 >= 20 }) >= Double(hours.count) * 0.6 { return .nightOwl }
        return .allRounder
    }
}

/// Today against the last time, set by set or split by split.
struct Ghost: Equatable, Sendable {
    /// Running total of the last session at each step.
    let marks: [Double]

    /// Positive is ahead. Nil after the last session's end, where nothing is left to race.
    func lead(step: Int, total: Double) -> Double? { marks.indices.contains(step) ? total - marks[step] : nil }

    /// Ahead of an earlier run in seconds, from its own distance and time samples. Positive is faster now.
    static func secondsAhead(meters: Double, seconds: Double, past: [(meters: Double, seconds: Double)]) -> Double? {
        guard let next = past.firstIndex(where: { $0.meters >= meters }) else { return nil }
        guard next > 0 else { return past[0].seconds - seconds }
        let a = past[next - 1], b = past[next]
        let share = b.meters > a.meters ? (meters - a.meters) / (b.meters - a.meters) : 0
        return a.seconds + share * (b.seconds - a.seconds) - seconds
    }
}

struct Challenge: Codable, Equatable, Identifiable, Sendable {
    /// Each person is compared with their own usual week or with a count that doesn't depend on strength, size or money.
    enum Metric: String, Codable, CaseIterable, Sendable { case sessions, trainingDays, minutes, shareOfUsualWeek }

    struct Entry: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let value: Double
    }

    let id: UUID
    var title: String
    var metric: Metric
    var starts: Date
    var ends: Date
    var goal: Double?

    enum Status: Sendable { case upcoming, running, over }
    func status(at now: Date) -> Status { now < starts ? .upcoming : now < ends ? .running : .over }

    /// Equal values share a place, and the next place is skipped.
    static func ranked(_ entries: [Entry]) -> [(place: Int, entry: Entry)] {
        let sorted = entries.sorted { ($1.value, $0.name) < ($0.value, $1.name) }
        return sorted.map { entry in (sorted.count { $0.value > entry.value } + 1, entry) }
    }

    func value(_ facts: [SessionFacts], usualWeekMinutes: Double?, calendar: Calendar = .current) -> Double? {
        let inside = facts.filter { $0.date >= starts && $0.date < ends }
        return switch metric {
        case .sessions: Double(inside.count)
        case .trainingDays: Double(Set(inside.map { calendar.startOfDay(for: $0.date) }).count)
        case .minutes: inside.map(\.minutes).reduce(0, +)
        case .shareOfUsualWeek: usualWeekMinutes.flatMap { usual in
            usual > 0 ? inside.map(\.minutes).reduce(0, +) / (usual * max(1, ends.timeIntervalSince(starts) / 604_800)) : nil }
        }
    }
}

/// Marks for things that really happened. Rare and never for opening the app.
struct Badge: Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case firstSession, sessions50, sessions100, sessions250, volume100t, volume1000t, run100k, run1000k, swim50k, climbedEverest, sends100, threeSportsWeek, comeback
        case firstPullUp, thousandPounds, firstV5, firstV7, fiveKUnder20, fasterSwimPace, firstBrick, steadySleep30, shoeRetired
    }

    /// What the special badges look at. Anything that is missing earns nothing.
    struct Sources: Sendable {
        var sets: [StrengthSet] = []
        var names: [UUID: String] = [:]
        var climbs: [ClimbEntry] = []
        var runs: [RunRecord] = []
        var swimTests: [SwimTest] = []
        var bricks: [Brick] = []
        /// The day a row of 30 steady nights ended, from `steadySleep`.
        var steadySleepOn: Date?
        var shoes: [ShoeStory] = []
    }
    let kind: Kind
    let earnedOn: Date
    var id: Kind { kind }

    /// Worked out from history, so deleting a session that earned one also takes it back.
    static func earned(_ facts: [SessionFacts], calendar: Calendar = .current) -> [Badge] {
        let sorted = facts.filter { $0.minutes > 0 }.sorted { $0.date < $1.date }
        var found: [Kind: Date] = [:]
        func earn(_ kind: Kind, _ date: Date) { if found[kind] == nil { found[kind] = date } }
        var volume = 0.0, run = 0.0, swim = 0.0, climbed = 0.0, sends = 0, before: Date?
        var weeks: [Date: Set<Discipline>] = [:]
        for (index, fact) in sorted.enumerated() {
            for (count, kind) in [(1, Kind.firstSession), (50, .sessions50), (100, .sessions100), (250, .sessions250)] where index + 1 == count { earn(kind, fact.date) }
            volume += fact.volumeKg ?? 0
            climbed += fact.climbedMeters ?? 0
            sends += fact.sends ?? 0
            if fact.discipline == .running { run += fact.meters ?? 0 }
            if fact.discipline == .swimming { swim += fact.meters ?? 0 }
            if volume >= 100_000 { earn(.volume100t, fact.date) }
            if volume >= 1_000_000 { earn(.volume1000t, fact.date) }
            if run >= 100_000 { earn(.run100k, fact.date) }
            if run >= 1_000_000 { earn(.run1000k, fact.date) }
            if swim >= 50_000 { earn(.swim50k, fact.date) }
            if climbed >= 8_848.86 { earn(.climbedEverest, fact.date) }
            if sends >= 100 { earn(.sends100, fact.date) }
            if let before, fact.date.timeIntervalSince(before) >= 28 * 86_400 { earn(.comeback, fact.date) }
            before = fact.date
            let week = calendar.dateInterval(of: .weekOfYear, for: fact.date)?.start ?? fact.date
            weeks[week, default: []].insert(fact.discipline)
            if weeks[week]?.count == 3 { earn(.threeSportsWeek, fact.date) }
        }
        return found.map { Badge(kind: $0, earnedOn: $1) }.sorted { $0.earnedOn < $1.earnedOn }
    }

    /// Badges for one certain thing, each on the day it first happened. Only measured or logged values count, never an estimate.
    static func earned(from sources: Sources) -> [Badge] {
        var found: [Kind: Date] = [:]
        func earn(_ kind: Kind, _ date: Date?) { if let date { found[kind] = date } }

        let sets = sources.sets.filter { $0.kind.isWorking && $0.reps > 0 }.sorted { $0.date < $1.date }
        earn(.firstPullUp, sets.first { set in
            let name = (sources.names[set.exercise] ?? "").lowercased().replacing("-", with: " ")
            return set.load != .assisted && ["pull up", "pullup", "chin up", "chinup"].contains { name.contains($0) } && !["assist", "band", "negative", "machine"].contains { name.contains($0) }
        }?.date)
        var best: [BigLift: Double] = [:]
        for set in sets where set.load == .external {
            guard let lift = sources.names[set.exercise].flatMap(BigLift.init(name:)) else { continue }
            best[lift] = max(best[lift] ?? 0, set.kg)
            if best.count == 3, best.values.reduce(0, +) >= Units.kg(pounds: 1_000) - 0.01 { earn(.thousandPounds, set.date); break }
        }

        let sends = sources.climbs.filter { $0.scale.isBouldering && $0.outcome.isSend }.sorted { $0.date < $1.date }
        for (kind, grade) in [(Kind.firstV5, "V5"), (.firstV7, "V7")] {
            guard let level = GradeScale.vScale.level(of: grade) else { continue }
            earn(kind, sends.first { ($0.scale.level(of: $0.grade) ?? -1) >= level }?.date)
        }
        // The whole run has to be under 20 minutes. A fast stretch inside a longer run isn't known.
        earn(.fiveKUnder20, sources.runs.filter { $0.isMeasured && $0.meters >= 5_000 && $0.seconds < 1_200 }.map(\.date).min())

        // Each pool has its own best pace.
        earn(.fasterSwimPace, Dictionary(grouping: sources.swimTests, by: \.courseUsed).values.compactMap { tests -> Date? in
            let tests = tests.sorted { $0.date < $1.date }
            guard let first = tests.first else { return nil }
            return tests.dropFirst().first { $0.pace < first.pace - 0.5 }?.date
        }.min())
        earn(.firstBrick, sources.bricks.compactMap(\.legs.last?.end).min())
        earn(.steadySleep30, sources.steadySleepOn)
        // 500 miles.
        earn(.shoeRetired, sources.shoes.filter { $0.km >= 804.672 }.compactMap(\.shoe.retiredOn).min())
        return found.map { Badge(kind: $0, earnedOn: $1) }.sorted { ($0.earnedOn, $0.kind.rawValue) < ($1.earnedOn, $1.kind.rawValue) }
    }

    /// The first day that ends a row of nights with bedtimes close together. A night without data starts the row again.
    static func steadySleep(_ nights: [Night], nights wanted: Int = 30, calendar: Calendar = .current) -> Date? {
        let nights = Dictionary(nights.map { (calendar.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { first, _ in first }).sorted { $0.key < $1.key }
        guard nights.count >= wanted else { return nil }
        for end in (wanted - 1)..<nights.count {
            let row = nights[(end - wanted + 1)...end]
            guard calendar.dateComponents([.day], from: row.first!.key, to: row.last!.key).day == wanted - 1 else { continue }
            if let spread = SleepBalance.spread(row.map(\.value.asleep.start), calendar: calendar), spread <= 45 { return row.last!.key }
        }
        return nil
    }
}
