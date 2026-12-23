import Foundation
import Observation

/// Who may see what. The athlete gives each thing to each person, and can take it back at any time.
@MainActor @Observable
final class SharingStore {
    typealias Grant = Tables.GrantRow
    enum Status: String, Sendable { case pending, approved, declined, revoked }

    /// Every grant this account gives or has.
    private(set) var state = ViewState<[Grant]>.loading
    /// What changed and when, newest first.
    private(set) var events: [Tables.SharingEventRow] = []
    private var lastLoaded: Date?

    /// Whose data is on screen. Changing it empties everything the last person's data filled.
    private(set) var scope: ViewerScope
    private(set) var friend: FriendSummary?

    private let context: AthleteContext
    private let history: HistoryStore

    init(_ context: AthleteContext, history: HistoryStore) {
        self.context = context
        self.history = history
        scope = .selfAccount(context.account)
    }

    func load() async {
        do {
            async let grants = context.backend.rows(Tables.grants)
            async let changes = context.backend.rows(Tables.sharingEvents, limit: 100)
            state = .ready(try await grants)
            events = try await changes
            lastLoaded = context.now()
            // A grant can close while the person's data is on screen.
            if !scope.isSelf { open(self.scope(for: scope.subject, as: role(of: scope))) }
        } catch {
            guard let problem = Problem(error) else { return }
            state = state.failing(with: problem, lastUpdated: lastLoaded)
        }
    }

    // MARK: - What this athlete gives

    var requests: [Grant] { (state.value ?? []).filter { $0.ownerId == context.account && $0.status == Status.pending.rawValue } }

    func given(to person: UUID, as role: SharingRole) -> Set<SharedMetric> {
        Set((state.value ?? []).filter { $0.ownerId == context.account && $0.viewerId == person && $0.role == role && $0.status == Status.approved.rawValue }
            .compactMap { SharedMetric(rawValue: $0.metric) })
    }

    /// The whole choice for one person. Anything left out closes at once.
    func give(_ metrics: Set<SharedMetric>, to person: UUID, as role: SharingRole) async throws {
        struct Arguments: Encodable { var viewer: UUID, as_role: String, metrics: [String] }
        _ = try await context.backend.call("set_access", RowCoder.encoder.encode(Arguments(viewer: person, as_role: role.rawValue, metrics: metrics.map(\.rawValue).sorted())))
        await load()
    }

    func stopSharing(with person: UUID, as role: SharingRole) async throws { try await give([], to: person, as: role) }

    // MARK: - What this athlete sees

    private func role(of scope: ViewerScope) -> SharingRole { if case .coachViewingAthlete = scope { .coach } else { .friend } }

    func status(of metric: SharedMetric, from person: UUID) -> Status? {
        (state.value ?? []).filter { $0.ownerId == person && $0.viewerId == context.account && $0.metric == metric.rawValue }
            .compactMap { Status(rawValue: $0.status) }.max { $0 != .approved && $1 == .approved }
    }

    func ask(_ person: UUID, for metrics: Set<SharedMetric>, as role: SharingRole) async throws {
        struct Arguments: Encodable { var owner: UUID, as_role: String, metrics: [String] }
        _ = try await context.backend.call("request_access", RowCoder.encoder.encode(Arguments(owner: person, as_role: role.rawValue, metrics: metrics.map(\.rawValue).sorted())))
        await load()
    }

    func leave(_ person: UUID) async throws {
        _ = try await context.backend.call("leave_access", RowCoder.encoder.encode(["owner": person]))
        if scope.subject == person { open(.selfAccount(context.account)) }
        await load()
    }

    func scope(for person: UUID, as role: SharingRole) -> ViewerScope {
        guard person != context.account else { return .selfAccount(person) }
        let metrics = Set((state.value ?? []).filter { $0.ownerId == person && $0.viewerId == context.account && $0.status == Status.approved.rawValue }
            .compactMap { SharedMetric(rawValue: $0.metric) })
        return role == .coach ? .coachViewingAthlete(athleteID: person, approvedScopes: metrics) : .friend(userID: person, approvedScopes: metrics)
    }

    func open(_ next: ViewerScope) {
        guard next != scope else { return }
        scope = next
        friend = nil
    }

    // MARK: - A friend's summary

    struct FriendSummary: Equatable, Sendable {
        struct Night: Codable, Equatable, Sendable { var day: DayStamp, hours: Double }
        struct Recovery: Codable, Equatable, Sendable { var day: DayStamp, readiness: String }
        struct Food: Codable, Equatable, Sendable {
            var day: DayStamp, meals: Int, calories: Int?, proteinG: Double?
            enum CodingKeys: String, CodingKey { case day, meals, calories, proteinG = "protein_g" }
        }
        struct Tag: Codable, Equatable, Sendable { var day: DayStamp, tag: String, level: Int? }

        let person: UUID
        var sessions: Shown<[Tables.WorkoutRow]>
        /// Only the hours of a night. Nothing else about sleep leaves the friend's account.
        var sleep: Shown<[Night]>
        var recovery: Shown<[Recovery]>
        var food: Shown<[Food]>
        var tags: Shown<[Tag]>
        var delta: SelfVsFriendDelta
    }

    /// The last two weeks of the person on screen. The server checks every grant again.
    func loadFriend() async {
        let scope = scope
        guard !scope.isSelf else { return }
        let person = scope.subject, backend = context.backend, since = context.daysAgo(14)
        struct Owner: Encodable, Sendable { var owner: UUID, zone: String? }
        func list<Row: Decodable & Sendable>(_ function: String, _ metric: SharedMetric, zone: String? = nil, _ type: Row.Type) async -> [Row]? {
            guard scope.allows(metric) else { return nil }
            return try? await backend.call(function, Owner(owner: person, zone: zone), as: [Row].self)
        }
        async let sleep = list("shared_sleep", .sleepSummary, FriendSummary.Night.self)
        async let recovery = list("shared_recovery", .recoverySummary, FriendSummary.Recovery.self)
        async let food = list("shared_nutrition", .nutritionSummary, zone: context.calendar.timeZone.identifier, FriendSummary.Food.self)
        async let tags = list("shared_journal", .journalTags, FriendSummary.Tag.self)
        let sessions = scope.allows(.workouts) ? try? await backend.rows(Tables.workouts, [.equals("user_id", person), .atLeast("started_at", since)]) : nil

        let nights = await sleep, mine = history.current.facts.filter { $0.date >= since }
        func average(_ nights: [FriendSummary.Night]?) -> Double? {
            guard let nights, !nights.isEmpty else { return nil }
            return nights.map(\.hours).reduce(0, +) / Double(nights.count) * 60
        }
        let own = SelfVsFriendDelta.Side(sessions: history.state.value == nil ? nil : mine.count, minutes: history.state.value == nil ? nil : mine.map(\.minutes).reduce(0, +))
        let theirs = SelfVsFriendDelta.Side(sessions: sessions?.count, minutes: sessions.map { $0.compactMap(\.seconds).reduce(0, +) / 60 }, sleepMinutes: average(nights))
        let summary = FriendSummary(person: person, sessions: Shown(sessions, .workouts, for: scope), sleep: Shown(nights, .sleepSummary, for: scope),
                                    recovery: Shown(await recovery, .recoverySummary, for: scope), food: Shown(await food, .nutritionSummary, for: scope),
                                    tags: Shown(await tags, .journalTags, for: scope), delta: SelfVsFriendDelta(mine: own, theirs: theirs, scope: scope))
        // The athlete can switch to someone else while this loads.
        if self.scope == scope { friend = summary }
    }
}
