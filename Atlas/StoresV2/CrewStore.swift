import Foundation
import Observation

/// Challenges, invitations, stories, reactions and nudges between friends.
@MainActor @Observable
final class CrewStore {
    private(set) var state = ViewState<[Tables.ChallengeRow]>.loading
    private(set) var members: [UUID: [Tables.MemberRow]] = [:]
    private(set) var boards: [UUID: [Challenge.Entry]] = [:]
    /// People who joined and have no number yet, such as without a usual week to compare with.
    private(set) var unranked: [UUID: Set<UUID>] = [:]
    /// Names of friends. Someone who isn't a friend has none here.
    private(set) var names: [UUID: String] = [:]
    private(set) var invites: [Tables.InviteRow] = []
    private(set) var stories: [Tables.StoryRow] = []
    private(set) var reactions: [UUID: [Tables.ReactionRow]] = [:]
    private(set) var nudges: [Tables.NudgeRow] = []
    private(set) var blocked: Set<UUID> = []
    private var pictures: [String: Data] = [:]
    private var lastLoaded: Date?
    private let context: AthleteContext

    init(_ context: AthleteContext) { self.context = context }

    private struct Friend: Decodable, Sendable { var id: UUID, display_name: String? }

    func load() async {
        do {
            let backend = context.backend
            async let challenges = backend.rows(Tables.challenges)
            async let people = backend.rows(Tables.members)
            async let sessions = backend.rows(Tables.invites, [.atLeast("starts_at", context.daysAgo(1))])
            async let pictures = backend.rows(Tables.stories, limit: 200)
            async let hints = backend.rows(Tables.nudges, [.equals("to_user", context.account)], limit: 50)
            async let blocks = backend.rows(Tables.blocks)
            async let friends = backend.call("friend_names", [String: String](), as: [Friend].self)
            let found = try await challenges
            members = Dictionary(grouping: try await people, by: \.challengeId)
            invites = try await sessions
            stories = try await pictures.filter { $0.expiresAt > context.now() }
            nudges = try await hints
            // Without the names the rest still works.
            if let friends = try? await friends { names = Dictionary(friends.map { ($0.id, $0.display_name ?? "") }, uniquingKeysWith: { first, _ in first }) }
            blocked = Set(try await blocks.map(\.blockedId))
            state = found.isEmpty ? .empty : .ready(found)
            lastLoaded = context.now()
            await clearOldStories(try await pictures)
        } catch {
            guard let problem = Problem(error) else { return }
            state = state.failing(with: problem, lastUpdated: lastLoaded)
        }
    }

    // MARK: - Challenges

    /// Nobody's numbers are visible until they join.
    func create(_ challenge: Challenge, inviting friends: Set<UUID>) async throws {
        let row = Tables.ChallengeRow(id: challenge.id, creatorId: context.account, title: challenge.title, metric: challenge.metric, goal: challenge.goal,
                                      zone: context.calendar.timeZone.identifier, startsAt: challenge.starts, endsAt: challenge.ends)
        try await context.backend.save(row, in: Tables.challenges)
        let people = [Tables.MemberRow(challengeId: row.id, userId: context.account, status: "joined")] + friends.subtracting(blocked).sorted { $0.uuidString < $1.uuidString }
            .map { Tables.MemberRow(challengeId: row.id, userId: $0, status: "invited") }
        try await context.backend.write(.saving(people, in: Tables.members))
        await load()
    }

    func answer(_ challenge: UUID, join: Bool) async throws {
        try await context.backend.change(Tables.members, ["status": join ? "joined" : "left"], [.equals("challenge_id", challenge), .equals("user_id", context.account)])
        await load()
    }

    func status(in challenge: UUID) -> String? { members[challenge]?.first { $0.userId == context.account }?.status }

    /// The server counts, so nobody can send a better number.
    func loadBoard(_ challenge: UUID) async throws {
        struct Line: Decodable { var user_id: UUID, value: Double? }
        let lines = try await context.backend.call("challenge_board", ["challenge": challenge], as: [Line].self)
        boards[challenge] = lines.compactMap { line in line.value.map { Challenge.Entry(id: line.user_id, name: names[line.user_id] ?? "", value: $0) } }
        unranked[challenge] = Set(lines.filter { $0.value == nil }.map(\.user_id))
    }

    func ranking(_ challenge: UUID) -> [(place: Int, entry: Challenge.Entry)] { Challenge.ranked(boards[challenge] ?? []) }

    func delete(_ challenge: UUID) async throws {
        try await context.backend.delete(from: Tables.challenges, [.equals("id", challenge)])
        await load()
    }

    // MARK: - Invitations

    func invite(_ friend: UUID, to discipline: Discipline, at start: Date, place: String?, note: String?) async throws {
        try await context.backend.save(Tables.InviteRow(id: UUID(), hostId: context.account, guestId: friend, discipline: discipline, place: place, note: note, startsAt: start, status: "pending"), in: Tables.invites)
        await load()
    }

    func answer(_ invite: Tables.InviteRow, accept: Bool) async throws {
        try await context.backend.change(Tables.invites, ["status": accept ? "accepted" : "declined"], [.equals("id", invite.id)])
        await load()
    }

    func cancel(_ invite: Tables.InviteRow) async throws {
        try await context.backend.change(Tables.invites, ["status": "canceled"], [.equals("id", invite.id)])
        await load()
    }

    // MARK: - Stories

    /// Shares one picture with friends for a day. The athlete chooses it each time.
    func post(_ picture: Data, caption: String?, discipline: Discipline?) async throws {
        let id = UUID(), path = "\(context.account.uuidString.lowercased())/\(id.uuidString.lowercased()).jpg", now = context.now()
        try await context.backend.upload(picture, to: path, in: "stories", type: "image/jpeg")
        let row = Tables.StoryRow(id: id, userId: context.account, imagePath: path, caption: caption.map { String($0.prefix(300)) }, discipline: discipline,
                                  createdAt: now, expiresAt: now.addingTimeInterval(86_400))
        do {
            try await context.backend.save(row, in: Tables.stories)
        } catch {
            // A picture without a story would stay in the account unseen.
            try? await context.backend.remove([path], from: "stories")
            throw error
        }
        stories.insert(row, at: 0)
    }

    func picture(of story: Tables.StoryRow) async throws -> Data {
        if let data = pictures[story.imagePath] { return data }
        let data = try await context.backend.download(story.imagePath, from: "stories")
        pictures[story.imagePath] = data
        return data
    }

    func delete(_ story: Tables.StoryRow) async throws {
        try await context.backend.remove([story.imagePath], from: "stories")
        try await context.backend.delete(from: Tables.stories, [.equals("id", story.id)])
        stories.removeAll { $0.id == story.id }
        pictures[story.imagePath] = nil
    }

    /// Friends can't open an expired story. The owner's app takes the file away.
    private func clearOldStories(_ all: [Tables.StoryRow]) async {
        for story in all where story.userId == context.account && story.expiresAt <= context.now() { try? await delete(story) }
    }

    // MARK: - Reactions and nudges

    enum Reaction: String, CaseIterable, Sendable { case strong, fire, clap, wow }
    enum Item: String, Sendable { case workout, story }
    enum Nudge: String, CaseIterable, Sendable { case train, climb, run, rest }

    func loadReactions(_ items: [UUID]) async throws {
        guard !items.isEmpty else { return }
        let found = Dictionary(grouping: try await context.backend.rows(Tables.reactions, [.anyOf("item_id", items)]), by: \.itemId)
        for id in items { reactions[id] = found[id] ?? [] }
    }

    /// One reaction for each item. A second one replaces the first.
    func react(_ reaction: Reaction?, to item: UUID, _ kind: Item) async throws {
        if let reaction {
            let row = Tables.ReactionRow(userId: context.account, itemKind: kind.rawValue, itemId: item, kind: reaction.rawValue)
            try await context.backend.save(row, in: Tables.reactions)
            reactions[item] = (reactions[item] ?? []).filter { $0.userId != context.account } + [row]
        } else {
            try await context.backend.delete(from: Tables.reactions, [.equals("user_id", context.account), .equals("item_id", item)])
            reactions[item]?.removeAll { $0.userId == context.account }
        }
    }

    /// False when the friend had one today already or doesn't want them. The app doesn't say which.
    func nudge(_ friend: UUID, _ nudge: Nudge) async throws -> Bool {
        struct Arguments: Encodable { var friend: UUID, what: String }
        return try await context.backend.call("send_nudge", Arguments(friend: friend, what: nudge.rawValue), as: Bool.self)
    }

    // MARK: - Safety

    /// Ends every way this person can reach the athlete.
    func block(_ person: UUID) async throws {
        try await context.backend.save(Tables.BlockRow(blockerId: context.account, blockedId: person), in: Tables.blocks)
        await load()
    }

    func unblock(_ person: UUID) async throws {
        try await context.backend.delete(from: Tables.blocks, [.equals("blocker_id", context.account), .equals("blocked_id", person)])
        await load()
    }

    func report(_ person: UUID, _ kind: Tables.ReportRow.Kind, item: UUID?, reason: Tables.ReportRow.Reason, note: String?) async throws {
        try await context.backend.save(Tables.ReportRow(id: UUID(), subjectId: person, kind: kind, itemId: item, reason: reason, note: note.map { String($0.prefix(1_000)) }), in: Tables.reports)
    }
}
