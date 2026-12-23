import Foundation

enum GradeScale: String, Codable, CaseIterable, Identifiable, Sendable {
    case vScale = "v_scale", font, yds, french, ewbank
    var id: Self { self }
    var isBouldering: Bool { self == .vScale || self == .font }

    /// Conversion tables differ between publishers, because no scale was made to fit another. Rows are from the
    /// international table on Mountain Project, and a converted grade is always shown as approximate.
    private static let boulder: [(v: String, font: [String])] = [
        ("VB", ["3"]), ("V0", ["4", "4+"]), ("V1", ["5"]), ("V2", ["5+"]), ("V3", ["6A", "6A+"]), ("V4", ["6B", "6B+"]),
        ("V5", ["6C", "6C+"]), ("V6", ["7A"]), ("V7", ["7A+"]), ("V8", ["7B", "7B+"]), ("V9", ["7C"]), ("V10", ["7C+"]),
        ("V11", ["8A"]), ("V12", ["8A+"]), ("V13", ["8B"]), ("V14", ["8B+"]), ("V15", ["8C"]), ("V16", ["8C+"]), ("V17", ["9A"]),
    ]
    private static let rope: [(yds: String, french: String, ewbank: String)] = [
        ("5.5", "4b", "13"), ("5.6", "4c", "14"), ("5.7", "5a", "15"), ("5.8", "5b", "16"),
        ("5.9", "5c", "17"), ("5.10a", "6a", "18"), ("5.10b", "6a+", "19"), ("5.10c", "6b", "20"),
        ("5.10d", "6b+", "21"), ("5.11a", "6c", "22"), ("5.11b", "6c", "23"), ("5.11c", "6c+", "24"),
        ("5.11d", "7a", "24"), ("5.12a", "7a+", "25"), ("5.12b", "7b", "26"), ("5.12c", "7b+", "27"),
        ("5.12d", "7c", "28"), ("5.13a", "7c+", "29"), ("5.13b", "8a", "29"), ("5.13c", "8a+", "30"),
        ("5.13d", "8b", "31"), ("5.14a", "8b+", "32"), ("5.14b", "8c", "33"), ("5.14c", "8c+", "34"),
        ("5.14d", "9a", "35"), ("5.15a", "9a+", "36"), ("5.15b", "9b", "37"), ("5.15c", "9b+", "38"),
        ("5.15d", "9c", "39"),
    ]

    /// The row of a grade. Boulders and routes have separate tables and are never compared.
    func level(of grade: String) -> Int? {
        let grade = ClimbingGradeSystem.baseGrade(grade).lowercased()
        return switch self {
        case .vScale: Self.boulder.firstIndex { $0.v.lowercased() == grade }
        case .font: Self.boulder.firstIndex { $0.font.contains { $0.lowercased() == grade } }
        case .yds: Self.rope.firstIndex { $0.yds == grade }
        case .french: Self.rope.firstIndex { $0.french == grade }
        case .ewbank: Self.rope.firstIndex { $0.ewbank == grade }
        }
    }

    /// The grades in another scale of the same kind of climbing, easiest first. Empty between boulders and routes.
    func convert(_ grade: String, to other: GradeScale) -> [String] {
        guard isBouldering == other.isBouldering, let level = level(of: grade) else { return [] }
        if self == other { return [grade] }
        if isBouldering { return other == .vScale ? [Self.boulder[level].v] : Self.boulder[level].font }
        // One grade can cover two rows of the other scale.
        let rows = Self.rope.indices.filter { name($0) == name(level) }
        return rows.map { other.name($0) }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// The name of a level in this scale.
    func name(_ level: Int) -> String {
        switch self {
        case .vScale: Self.boulder[level].v
        case .font: Self.boulder[level].font[0]
        case .yds: Self.rope[level].yds
        case .french: Self.rope[level].french
        case .ewbank: Self.rope[level].ewbank
        }
    }

    static func levels(bouldering: Bool) -> Range<Int> { bouldering ? boulder.indices : rope.indices }

    /// Color grades have no scale, because each gym has its own.
    init?(_ system: ClimbingGradeSystem) {
        switch system { case .vScale: self = .vScale; case .font: self = .font; case .yds: self = .yds; case .color: return nil }
    }
}

enum ClimbPlace: String, Codable, CaseIterable, Sendable { case indoor, outdoor }
enum ClimbMode: String, Codable, CaseIterable, Sendable { case boulder, topRope = "top_rope", lead, sport, trad }

/// How a climb ended. A flash is the first try with beta, and an onsight is the first try without.
enum ClimbOutcome: String, Codable, CaseIterable, Sendable {
    case attempt, send, flash, onsight
    var isSend: Bool { self != .attempt }
}

struct ClimbEntry: Equatable, Identifiable, Sendable {
    let id: UUID
    var session: UUID
    var date: Date
    var scale: GradeScale
    var grade: String
    /// Nil when nobody recorded how it was climbed.
    var mode: ClimbMode?
    /// Nil for climbs that were logged before Atlas asked.
    var place: ClimbPlace?
    var outcome: ClimbOutcome
    /// Tries with the one that worked.
    var attempts: Int
    var project: UUID?
    /// How far the best try got, from 0 to 100.
    var highPoint: Int?
    /// Meters climbed, when known.
    var meters: Double?
}

/// Sends by grade. Gym grades and rock grades are separate, so one can't make the other look better.
struct ClimbPyramid: Equatable, Sendable {
    struct Row: Equatable, Identifiable, Sendable {
        let level: Int
        let grade: String
        let sends: Int
        let firstTry: Int
        let tries: Int
        var id: Int { level }
    }

    /// Hardest first, with the empty rows between them.
    let rows: [Row]
    let place: ClimbPlace?
    var hardest: String? { rows.first?.grade }
    var sends: Int { rows.map(\.sends).reduce(0, +) }
    /// Share of sent climbs that went on the first try. Nil without a send.
    var firstTryShare: Double? { sends > 0 ? Double(rows.map(\.firstTry).reduce(0, +)) / Double(sends) : nil }

    /// The first grade below the top without enough sends under it: at least twice as many as the row above.
    var gap: String? {
        zip(rows, rows.dropFirst()).first { $1.sends < min($0.sends * 2, 8) }.map(\.1.grade)
    }

    init(_ climbs: [ClimbEntry], in scale: GradeScale, place: ClimbPlace?) {
        self.place = place
        let usable = climbs.filter { $0.scale.isBouldering == scale.isBouldering && $0.place == place }
            .compactMap { climb in climb.scale.level(of: climb.grade).map { (climb, $0) } }
        let byLevel = Dictionary(grouping: usable, by: \.1).mapValues { $0.map(\.0) }
        let sent = byLevel.filter { $0.value.contains { $0.outcome.isSend } }.map(\.key)
        guard let low = sent.min(), let high = sent.max() else {
            rows = []
            return
        }
        rows = (low...high).reversed().map { level in
            let climbs = byLevel[level] ?? []
            return Row(level: level, grade: scale.name(level), sends: climbs.filter(\.outcome.isSend).count,
                       firstTry: climbs.filter { $0.outcome == .flash || $0.outcome == .onsight }.count,
                       tries: climbs.map { max(1, $0.attempts) }.reduce(0, +))
        }
    }
}

struct ClimbProject: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var scale: GradeScale
    var grade: String
    var place: ClimbPlace
    var location: String?
    var notes: String?
    /// Links and files the athlete added. They stay private.
    var links: [URL] = []
    var photo: String?
    /// The day the gym takes the climb down.
    var resetsOn: Date?
    var archived = false

    struct Progress: Equatable, Sendable {
        let sessions: Int
        let tries: Int
        let highPoint: Int?
        let lastTried: Date?
        let sentOn: Date?
        /// Days until the gym resets the climb. Nil without a date, or once it is sent.
        let daysLeft: Int?
    }

    func progress(_ climbs: [ClimbEntry], now: Date, calendar: Calendar = .current) -> Progress {
        let own = climbs.filter { $0.project == id }.sorted { $0.date < $1.date }
        let sent = own.first { $0.outcome.isSend }?.date
        let left = resetsOn.flatMap { calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0)).day }
        return Progress(sessions: Set(own.map(\.session)).count, tries: own.map { max(1, $0.attempts) }.reduce(0, +),
                        highPoint: sent != nil ? 100 : own.compactMap(\.highPoint).max(), lastTried: own.last?.date, sentOn: sent,
                        daysLeft: sent == nil ? left.map { max(0, $0) } : nil)
    }
}
