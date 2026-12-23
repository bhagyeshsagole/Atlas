import Foundation
import os
import Supabase
import Testing
@testable import Atlas

/// The real migrations on a throwaway Postgres. `tools/astra/verify` starts it for these suites.
/// Every person signs in and sends real requests, so the row policies decide what happens.
enum LocalDatabase {
    static var isRunning: Bool { ProcessInfo.processInfo.environment["ATLAS_LOCAL_DB"] == "1" }

    struct Person: Sendable {
        let id: UUID
        let client: SupabaseClient
        var key: AnyJSON { .string(id.atlasId) }
    }

    static func client() -> SupabaseClient {
        StubServer.build {
            SupabaseClient(
                supabaseURL: URL(string: "http://127.0.0.1:54324")!, supabaseKey: "local-simulator-only",
                options: .init(auth: .init(storage: MemoryStorage(), autoRefreshToken: false, emitLocalSessionAsInitialSession: true))
            )
        }
    }

    /// Signs up a new account.
    static func person() async throws -> Person {
        let client = client()
        let session = try await client.auth.signIn(email: UUID().atlasId + "@atlas.invalid", password: "654321")
        return Person(id: session.user.id, client: client)
    }

    private final class MemoryStorage: AuthLocalStorage {
        private let values = OSAllocatedUnfairLock(initialState: [String: Data]())
        func store(key: String, value: Data) throws { values.withLock { $0[key] = value } }
        func retrieve(key: String) throws -> Data? { values.withLock { $0[key] } }
        func remove(key: String) throws { values.withLock { $0[key] = nil } }
    }
}

extension Trait where Self == ConditionTrait {
    static var localDatabase: Self { .enabled(if: LocalDatabase.isRunning, "Run through tools/astra/verify, which starts the database") }
}

/// One athlete and everyone who might look at their data.
struct Circle: Sendable {
    let athlete, friend, privateFriend, pendingFriend, coach, pendingCoach, formerCoach, stranger: LocalDatabase.Person
    let anonymous = LocalDatabase.client()

    init() async throws {
        async let people = (LocalDatabase.person(), LocalDatabase.person(), LocalDatabase.person(), LocalDatabase.person())
        async let others = (LocalDatabase.person(), LocalDatabase.person(), LocalDatabase.person(), LocalDatabase.person())
        (athlete, friend, privateFriend, pendingFriend) = try await people
        (coach, pendingCoach, formerCoach, stranger) = try await others

        for person in [athlete, friend] { try await Self.share(person, workouts: true, meals: true, sleep: true) }
        try await Self.befriend(athlete, friend)
        try await Self.befriend(privateFriend, athlete)
        try await pendingFriend.client.from("friendships")
            .insert(["from_user": pendingFriend.key, "to_user": athlete.key]).execute()
        for person in [athlete, coach, pendingCoach, formerCoach] {
            try await person.client.from("profiles").insert(["id": person.key, "email": .string(person.id.atlasId + "@atlas.invalid")]).execute()
        }
        try await Self.request(coach: pendingCoach, for: athlete)
        for person in [coach, formerCoach] {
            try await Self.request(coach: person, for: athlete)
            try await Self.setStatus("active", coach: person, athlete: athlete, by: person)
        }
        try await Self.setStatus("ended", coach: formerCoach, athlete: athlete, by: athlete)
    }

    static func share(_ person: LocalDatabase.Person, workouts: Bool, meals: Bool, sleep: Bool) async throws {
        try await person.client.from("users").update([
            "share_workouts": AnyJSON.bool(workouts), "share_meals": .bool(meals), "share_sleep": .bool(sleep),
            "sharing_consent_at": .string("2026-01-01T00:00:00Z")
        ]).eq("id", value: person.id.atlasId).execute()
    }

    static func befriend(_ sender: LocalDatabase.Person, _ recipient: LocalDatabase.Person) async throws {
        try await sender.client.from("friendships").insert(["from_user": sender.key, "to_user": recipient.key]).execute()
        try await recipient.client.from("friendships").update(["status": "accepted"])
            .eq("from_user", value: sender.id.atlasId).eq("to_user", value: recipient.id.atlasId).execute()
    }

    static func request(coach: LocalDatabase.Person, for athlete: LocalDatabase.Person) async throws {
        try await athlete.client.from("coach_athlete_relationships")
            .insert(["coach_id": coach.key, "athlete_id": athlete.key, "status": "pending"]).execute()
    }

    @discardableResult
    static func setStatus(_ status: String, coach: LocalDatabase.Person, athlete: LocalDatabase.Person,
                          by person: LocalDatabase.Person) async throws -> Int {
        try await person.client.from("coach_athlete_relationships").update(["status": status])
            .eq("coach_id", value: coach.id.atlasId).eq("athlete_id", value: athlete.id.atlasId)
            .select("id").execute().value(as: [AnyJSON].self).count
    }
}

private extension PostgrestResponse<Void> {
    func value<Value: Decodable>(as type: Value.Type) throws -> Value { try JSONDecoder().decode(type, from: data) }
}

typealias Row = [String: AnyJSON]

extension SupabaseClient {
    /// Rows this person can see. A refusal counts as none.
    func visible(_ table: String, _ match: [String: String]) async -> [Row] {
        var query = from(table).select()
        for (column, value) in match { query = query.eq(column, value: value) }
        return (try? await query.execute().value) ?? []
    }

    @discardableResult
    func add(_ table: String, _ row: Row) async throws -> Row {
        try await from(table).insert(row).select().single().execute().value
    }

    func defaultExercise() async throws -> String {
        let rows: [Row] = try await from("exercises").select("id").eq("is_default", value: true).order("name").limit(1).execute().value
        return try #require(rows.first?["id"]?.stringValue)
    }

    /// How many rows an update or delete reached. A refusal counts as none.
    func changed(_ table: String, _ match: [String: String], set row: Row) async -> Int {
        guard var query = try? from(table).update(row) else { return 0 }
        for (column, value) in match { query = query.eq(column, value: value) }
        let rows: [Row]? = try? await query.select().execute().value
        return rows?.count ?? 0
    }

    func removed(_ table: String, _ match: [String: String]) async -> Int {
        var query = from(table).delete()
        for (column, value) in match { query = query.eq(column, value: value) }
        let rows: [Row]? = try? await query.select().execute().value
        return rows?.count ?? 0
    }
}

/// What each person may do with rows that belong to the athlete.
struct Contract: Sendable {
    let table: String
    var owner = "user_id"
    var friendReads = false
    var coachReads = false
    var canUpdate = true
    var canDelete = true
    /// A column the owner can change, with its new value.
    let change: Row

    /// `row` belongs to the athlete. `match` finds it.
    func check(_ circle: Circle, row: Row, match: [String: String], sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let readers: [(String, LocalDatabase.Person, Bool)] = [
            ("friend", circle.friend, friendReads), ("coach", circle.coach, coachReads),
            ("friend without consent", circle.privateFriend, false), ("pending friend", circle.pendingFriend, false),
            ("pending coach", circle.pendingCoach, false), ("former coach", circle.formerCoach, false), ("stranger", circle.stranger, false)
        ]
        #expect(await circle.athlete.client.visible(table, match).count == 1, "owner reads", sourceLocation: sourceLocation)
        for (name, person, reads) in readers {
            #expect(await person.client.visible(table, match).count == (reads ? 1 : 0), "\(name) reads", sourceLocation: sourceLocation)
            #expect(await person.client.changed(table, match, set: change) == 0, "\(name) updates", sourceLocation: sourceLocation)
            #expect(await person.client.removed(table, match) == 0, "\(name) deletes", sourceLocation: sourceLocation)
            var forged = row
            forged["id"] = nil
            await #expect(throws: PostgrestError.self, "\(name) writes as the owner", sourceLocation: sourceLocation) {
                try await person.client.add(table, forged)
            }
        }
        #expect(await circle.anonymous.visible(table, match).isEmpty, "anonymous reads", sourceLocation: sourceLocation)
        #expect(await circle.anonymous.changed(table, match, set: change) == 0, "anonymous updates", sourceLocation: sourceLocation)
        #expect(await circle.anonymous.removed(table, match) == 0, "anonymous deletes", sourceLocation: sourceLocation)

        if canUpdate {
            #expect(await circle.athlete.client.changed(table, match, set: change) == 1, "owner updates", sourceLocation: sourceLocation)
            if row[owner] == circle.athlete.key {
                #expect(await circle.athlete.client.changed(table, match, set: [owner: circle.stranger.key]) == 0,
                        "owner gives the row away", sourceLocation: sourceLocation)
            }
        }
        #expect(await circle.athlete.client.visible(table, match).count == 1, "the row is still there", sourceLocation: sourceLocation)
        if canDelete {
            #expect(await circle.athlete.client.removed(table, match) == 1, "owner deletes", sourceLocation: sourceLocation)
        }
    }
}
