import Foundation
import Observation

/// Check-ins, comments, targets and the weekly summary, for the athlete and for the coach.
@MainActor @Observable
final class CoachingStore {
    typealias CheckIn = Tables.CheckInRow
    typealias Comment = Tables.CommentRow
    typealias Target = Tables.TargetRow

    private(set) var checkIns = ViewState<[CheckIn]>.loading
    private(set) var targets: [Target] = []
    private(set) var digest = ViewState<WeeklyDigest>.loading
    /// The week before, for the changes.
    private(set) var lastDigest: WeeklyDigest?
    private(set) var comments: [String: [Comment]] = [:]
    private var lastLoaded: Date?
    private let context: AthleteContext

    init(_ context: AthleteContext) { self.context = context }

    func load() async {
        let start = context.sync.mark
        do {
            await context.sync.settle()
            async let checks = context.backend.rows(Tables.checkIns)
            async let plans = context.backend.rows(Tables.targets)
            let found = await context.sync.merged(try await checks, "check_ins", since: start) { $0.id }
            targets = try await plans
            checkIns = found.isEmpty ? .empty : .ready(found)
            lastLoaded = context.now()
        } catch {
            guard let problem = Problem(error) else { return }
            // A check-in that still waits is worth showing on its own.
            let mine = await context.sync.merged(checkIns.value ?? [], "check_ins", since: start) { $0.id }
            checkIns = (mine.isEmpty ? checkIns : .ready(mine)).failing(with: problem, lastUpdated: lastLoaded)
        }
    }

    // MARK: - Weekly summary

    /// The coach sees only what the athlete shares. A part that isn't shared is missing and never zero.
    func loadDigest(of athlete: UUID, week date: Date) async {
        struct Arguments: Encodable { var athlete: UUID, week_start: DayStamp, zone: String }
        let week = WeeklyDigest.week(of: date, calendar: context.calendar), zone = context.calendar.timeZone.identifier
        let before = context.calendar.date(byAdding: .day, value: -7, to: week.start) ?? week.start
        do {
            async let current = context.backend.call("weekly_digest", Arguments(athlete: athlete, week_start: context.day(week.start), zone: zone), as: WeeklyDigest.self)
            async let earlier = context.backend.call("weekly_digest", Arguments(athlete: athlete, week_start: context.day(before), zone: zone), as: WeeklyDigest.self)
            let found = try await current
            lastDigest = try? await earlier
            digest = .ready(found)
        } catch {
            guard let problem = Problem(error) else { return }
            // Another athlete's week must not stay on screen.
            digest = problem == .offline ? .offline(digest.value.flatMap { $0.athlete == athlete ? $0 : nil }) : .failed(problem)
        }
    }

    var notes: [WeeklyDigest.Note] { digest.value?.notes(comparedTo: lastDigest) ?? [] }

    // MARK: - Check-ins

    /// The athlete's answers for this week, or a new empty one.
    func checkIn(for coach: UUID, on date: Date) -> CheckIn {
        let week = context.day(WeeklyDigest.week(of: date, calendar: context.calendar).start)
        return checkIns.value?.first { $0.athleteId == context.account && $0.coachId == coach && $0.weekStart == week }
            ?? CheckIn(id: UUID(), athleteId: context.account, coachId: coach, weekStart: week, energy: nil, soreness: nil, stress: nil, wins: nil, struggles: nil, question: nil)
    }

    /// Works without a connection. The coach can answer once it arrived.
    func send(_ checkIn: CheckIn) {
        var list = checkIns.value ?? []
        list.removeAll { $0.id == checkIn.id }
        checkIns = .ready([checkIn] + list)
        context.sync.save(checkIn, in: Tables.checkIns, id: checkIn.id)
    }

    /// Only the coach of this check-in. The server refuses anyone else.
    func reply(_ text: String, to checkIn: CheckIn) async throws {
        try await context.backend.change(Tables.checkIns, ["reply": text], [.equals("id", checkIn.id)])
        await load()
    }

    // MARK: - Comments

    enum Anchor: Hashable, Sendable {
        case workout(UUID), set(UUID), meal(UUID), assignment(UUID), day(DayStamp)
        var kind: String { switch self { case .workout: "workout"; case .set: "set"; case .meal: "meal"; case .assignment: "assignment"; case .day: "day" } }
        var item: UUID? { switch self { case .workout(let id), .set(let id), .meal(let id), .assignment(let id): id; case .day: nil } }
        var day: DayStamp? { if case .day(let day) = self { day } else { nil } }
        fileprivate func key(_ athlete: UUID) -> String { "\(athlete)/\(kind)/\(item?.uuidString ?? day?.text ?? "")" }
    }

    func comments(on anchor: Anchor, of athlete: UUID) -> [Comment] { comments[anchor.key(athlete)] ?? [] }

    func loadComments(on anchor: Anchor, of athlete: UUID) async throws {
        let place = anchor.item.map { RowFilter.equals("anchor_id", $0) } ?? .equals("anchor_day", anchor.day?.text ?? "")
        let found = try await context.backend.rows(Tables.comments, [.equals("athlete_id", athlete), .equals("anchor", anchor.kind), place])
        comments[anchor.key(athlete)] = found.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    func comment(_ text: String, on anchor: Anchor, of athlete: UUID) async throws {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        let row = Comment(id: UUID(), athleteId: athlete, authorId: context.account, anchor: anchor.kind, anchorId: anchor.item, anchorDay: anchor.day,
                          body: String(body.prefix(2_000)), createdAt: context.now(), readAt: nil)
        try await context.backend.save(row, in: Tables.comments)
        comments[anchor.key(athlete), default: []].append(row)
    }

    func delete(_ comment: Comment) async throws {
        try await context.backend.delete(from: Tables.comments, [.equals("id", comment.id)])
        for key in comments.keys { comments[key]?.removeAll { $0.id == comment.id } }
    }

    // MARK: - Targets from the coach

    enum Plan: Equatable, Sendable {
        case nutrition(MacroTargets), trainingDays(Int), sleep(hours: Double), habit(String)

        private struct Number: Codable { var value: Double }
        private struct Words: Codable { var text: String }
        var kind: String { switch self { case .nutrition: "nutrition"; case .trainingDays: "training_days"; case .sleep: "sleep"; case .habit: "habit" } }

        /// Nil for a kind from a newer version.
        init?(_ target: Target) {
            let data = target.payload.data
            switch target.kind {
            case "nutrition": guard let value = try? RowCoder.read(MacroTargets.self, data) else { return nil }; self = .nutrition(value)
            case "training_days": guard let value = try? RowCoder.read(Number.self, data) else { return nil }; self = .trainingDays(Int(value.value))
            case "sleep": guard let value = try? RowCoder.read(Number.self, data) else { return nil }; self = .sleep(hours: value.value)
            case "habit": guard let value = try? RowCoder.read(Words.self, data) else { return nil }; self = .habit(value.text)
            default: return nil
            }
        }

        fileprivate func payload() throws -> JSONText {
            let data = switch self {
            case .nutrition(let targets): try RowCoder.encoder.encode(targets)
            case .trainingDays(let days): try RowCoder.encoder.encode(Number(value: Double(days)))
            case .sleep(let hours): try RowCoder.encoder.encode(Number(value: hours))
            case .habit(let text): try RowCoder.encoder.encode(Words(text: text))
            }
            return JSONText(data: data)
        }
    }

    /// The athlete has to accept a target before it counts.
    func propose(_ plan: Plan, to athlete: UUID) async throws {
        try await context.backend.save(Target(id: UUID(), athleteId: athlete, coachId: context.account, kind: plan.kind, payload: plan.payload(), status: "pending", createdAt: nil), in: Tables.targets)
        await load()
    }

    func answer(_ target: Target, accept: Bool) async throws {
        try await context.backend.change(Tables.targets, ["status": accept ? "accepted" : "declined"], [.equals("id", target.id)])
        await load()
    }

    func withdraw(_ target: Target) async throws {
        try await context.backend.change(Tables.targets, ["status": "withdrawn"], [.equals("id", target.id)])
        await load()
    }
}
