import Foundation

/// What a person can let someone else see. Each one is asked for and given separately.
enum SharedMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case workouts, climbing, nutritionSummary = "nutrition_summary", sleepSummary = "sleep_summary", recoverySummary = "recovery_summary"
    case bodyMetrics = "body_metrics", journalTags = "journal_tags"
    var id: Self { self }
    /// Comes from Apple Health or a wearable, so sharing it needs its own clear yes.
    var isHealth: Bool { [.sleepSummary, .recoverySummary, .bodyMetrics].contains(self) }
}

enum SharingRole: String, Codable, CaseIterable, Sendable { case coach, friend, partner }

/// Whose data a screen shows, and what the viewer may do with it.
enum ViewerScope: Equatable, Hashable, Sendable {
    case selfAccount(UUID)
    case friend(userID: UUID, approvedScopes: Set<SharedMetric>)
    case coachViewingAthlete(athleteID: UUID, approvedScopes: Set<SharedMetric>)

    var subject: UUID {
        switch self {
        case .selfAccount(let id), .friend(let id, _), .coachViewingAthlete(let id, _): id
        }
    }

    var isSelf: Bool { if case .selfAccount = self { true } else { false } }

    func allows(_ metric: SharedMetric) -> Bool {
        switch self {
        case .selfAccount: true
        case .friend(_, let scopes), .coachViewingAthlete(_, let scopes): scopes.contains(metric)
        }
    }

    /// Only the owner changes their own records. A coach writes through comments, assignments and targets.
    var canEdit: Bool { isSelf }
    var canComment: Bool { true }
    var canAssign: Bool { if case .coachViewingAthlete = self { true } else { false } }

    func checkEdit() throws { if !canEdit { throw Problem.notAllowed } }

    /// Separates cached values by person, role and approvals. A revoked approval changes the key, so an old copy can't be read again.
    func cacheKey(_ name: String) -> String {
        switch self {
        case .selfAccount(let id): "self.\(id.uuidString.lowercased()).\(name)"
        case .friend(let id, let scopes): "friend.\(id.uuidString.lowercased()).\(Self.mark(scopes)).\(name)"
        case .coachViewingAthlete(let id, let scopes): "coach.\(id.uuidString.lowercased()).\(Self.mark(scopes)).\(name)"
        }
    }

    private static func mark(_ scopes: Set<SharedMetric>) -> String { scopes.map(\.rawValue).sorted().joined(separator: "+") }
}

/// A value on someone's screen. A hidden value says that it is hidden and never why or how much.
enum Shown<Value> {
    case shown(Value)
    case hiddenByPrivacySetting(SharedMetric)
    case notRecorded

    init(_ value: Value?, _ metric: SharedMetric, for scope: ViewerScope) {
        // Hidden comes first, so a viewer can't tell missing from hidden.
        guard scope.allows(metric) else { self = .hiddenByPrivacySetting(metric); return }
        self = value.map(Shown.shown) ?? .notRecorded
    }

    var value: Value? { if case .shown(let value) = self { value } else { nil } }
}

extension Shown: Equatable where Value: Equatable {}
extension Shown: Sendable where Value: Sendable {}

/// Values kept in memory for one viewer. Changing person or approvals drops everything from the last one.
struct ScopedCache<Value> {
    private(set) var scope: ViewerScope
    private var values: [String: (value: Value, date: Date)] = [:]

    init(_ scope: ViewerScope) { self.scope = scope }

    mutating func open(_ next: ViewerScope) {
        guard next != scope else { return }
        scope = next
        values = [:]
    }

    /// Ignores an answer that belongs to a person who is no longer on screen.
    mutating func store(_ value: Value, _ name: String, for owner: ViewerScope, at date: Date) {
        if owner == scope { values[owner.cacheKey(name)] = (value, date) }
    }

    func value(_ name: String) -> (value: Value, date: Date)? { values[scope.cacheKey(name)] }
}

/// Two people side by side over the same period. Each number is there only when both sides share it.
struct SelfVsFriendDelta: Equatable, Sendable {
    struct Side: Equatable, Sendable {
        var sessions: Int?
        var minutes: Double?
        var sends: Int?
        var meters: Double?
        var sleepMinutes: Double?
    }

    enum Line: String, CaseIterable, Sendable {
        case sessions, minutes, sends, meters, sleep
        var metric: SharedMetric { self == .sends ? .climbing : self == .sleep ? .sleepSummary : .workouts }
    }

    struct Row: Equatable, Identifiable, Sendable {
        let line: Line
        let mine: Double?
        let theirs: Shown<Double>
        /// Mine minus theirs. Nil when either is missing.
        var difference: Double? { mine.flatMap { mine in theirs.value.map { mine - $0 } } }
        var id: Line { line }
    }

    let rows: [Row]

    init(mine: Side, theirs: Side, scope: ViewerScope) {
        func value(_ side: Side, _ line: Line) -> Double? {
            switch line {
            case .sessions: side.sessions.map(Double.init)
            case .minutes: side.minutes
            case .sends: side.sends.map(Double.init)
            case .meters: side.meters
            case .sleep: side.sleepMinutes
            }
        }
        rows = Line.allCases.map { Row(line: $0, mine: value(mine, $0), theirs: Shown(value(theirs, $0), $0.metric, for: scope)) }
    }
}
