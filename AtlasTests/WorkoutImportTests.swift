import Foundation
import HealthKit
import Testing
@testable import Atlas

@MainActor
@Suite("F-293 Health workout import")
struct WorkoutImportTests {
    private let day: TimeInterval = 24 * 60 * 60
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    @Test("The first import reads all history in batches and a repeat adds nothing")
    func historyThenRepeat() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = (0..<45).map { .fixture(start: start + Double($0) * day, type: .running) }
        var counts: [Int] = []
        let first = try await phone.sync(to: atlas, account) { counts.append($0.processed) }
        #expect(first == .init(found: 45, processed: 45, saved: 45))
        #expect(phone.asked == [nil])
        #expect(phone.batches == [20, 20, 5])
        #expect(counts == Array(0...45))

        let second = try await phone.sync(to: atlas, account)
        #expect(second.saved == 0 && second.found == 0)
        #expect(atlas.rows.count == 45)
        // A new device has no progress, so it reads everything and recognizes each workout.
        phone.progress = [:]
        phone.batches = []
        let reinstalled = try await phone.sync(to: atlas, account)
        #expect(reinstalled == .init(found: 45, processed: 45, duplicates: 45))
        #expect(phone.batches.isEmpty)
        #expect(atlas.rows.count == 45)
    }

    @Test("Later imports add new workouts and one the watch delivered late")
    func incremental() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = [.fixture(start: start), .fixture(start: start + 10 * day)]
        _ = try await phone.sync(to: atlas, account)
        phone.workouts += [.fixture(start: start + 6 * day), .fixture(start: start + 11 * day)]
        let next = try await phone.sync(to: atlas, account)
        #expect(phone.asked.last == .some(start + 3 * day))
        #expect(next == .init(found: 2, processed: 2, saved: 2))
        #expect(atlas.rows.count == 4)
    }

    @Test("A workout the athlete deleted from Atlas stays deleted")
    func deletion() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = [.fixture(start: start), .fixture(start: start + day)]
        _ = try await phone.sync(to: atlas, account)
        atlas.rows.removeAll { $0.health == phone.workouts[1].hkUUID }
        _ = try await phone.sync(to: atlas, account)
        #expect(atlas.rows.map(\.health) == [phone.workouts[0].hkUUID])
    }

    @Test("A failed save is retried later, even when newer workouts were saved")
    func retry() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = (0..<30).map { .fixture(start: start + Double($0) * day) }
        atlas.refuses = [phone.workouts[2].hkUUID]
        let first = try await phone.sync(to: atlas, account)
        #expect(first.saved == 29 && first.failed == 1)
        atlas.refuses = []
        let second = try await phone.sync(to: atlas, account)
        #expect(second == .init(found: 1, processed: 1, saved: 1))
        #expect(Set(atlas.rows.map(\.health)) == Set(phone.workouts.map(\.hkUUID)))
        #expect(atlas.rows.count == 30)
    }

    @Test("Run details that failed are added to the saved workout, not to a copy")
    func missingDetails() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = [.fixture(start: start, type: .running)]
        atlas.losesDetails = true
        #expect(try await phone.sync(to: atlas, account).failed == 1)
        #expect(atlas.rows.map(\.hasDetails) == [false])
        atlas.losesDetails = false
        #expect(try await phone.sync(to: atlas, account).saved == 1)
        #expect(atlas.rows.map(\.hasDetails) == [true])
    }

    @Test("Nothing is written when the saved list or the matching lookup fails")
    func lookupFailure() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = [.fixture(start: start)]
        atlas.listFails = true
        await #expect(throws: URLError.self) { try await phone.sync(to: atlas, account) }
        #expect(phone.progress[account] == nil)
        atlas.listFails = false
        atlas.matchFails = true
        #expect(try await phone.sync(to: atlas, account).failed == 1)
        #expect(atlas.rows.isEmpty)
        atlas.matchFails = false
        #expect(try await phone.sync(to: atlas, account).saved == 1)
    }

    @Test("Unreadable Health data is never recorded as an empty history")
    func lockedPhone() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.locked = true
        await #expect(throws: HKError.self) { try await phone.sync(to: atlas, account) }
        phone.locked = false
        phone.workouts = [.fixture(start: start)]
        _ = try await phone.sync(to: atlas, account)
        #expect(phone.asked == [nil, nil])
        #expect(atlas.rows.count == 1)
    }

    @Test("An outage stops the import after one batch and the next one finishes it")
    func outage() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        phone.workouts = (0..<50).map { .fixture(start: start + Double($0) * day) }
        atlas.refuses = Set(phone.workouts.map(\.hkUUID))
        #expect(try await phone.sync(to: atlas, account) == .init(found: 50, processed: 20, failed: 20))
        atlas.refuses = []
        #expect(try await phone.sync(to: atlas, account).saved == 50)
        #expect(atlas.rows.count == 50)
    }

    @Test("Switching accounts stops the import and keeps each account's progress apart")
    func accountSwitch() async throws {
        let phone = Phone(), atlas = Records(), first = UUID(), second = UUID()
        phone.workouts = (0..<5).map { .fixture(start: start + Double($0) * day) }
        phone.current = first
        atlas.onInsert = { if atlas.rows.count == 2 { phone.current = second } }
        await #expect(throws: CancellationError.self) { try await phone.sync(to: atlas, first) }
        #expect(atlas.rows.count == 2 && atlas.rows.allSatisfy { $0.owner == first })

        atlas.onInsert = {}
        #expect(try await phone.sync(to: atlas, second).saved == 5)
        #expect(atlas.rows.filter { $0.owner == second }.count == 5)
        phone.current = first
        #expect(try await phone.sync(to: atlas, first).saved == 3)
        #expect(atlas.rows.filter { $0.owner == first }.count == 5)
    }

    @Test("A partly overlapping session joins the workout logged in Atlas")
    func overlap() async throws {
        let phone = Phone(), atlas = Records(), account = UUID()
        let lift = Records.Row(owner: account, type: "lift", start: start, end: start + 3600)
        atlas.rows = [lift, .init(owner: account, type: "lift", start: start - 7000, end: start - 6000)]
        phone.workouts = [.fixture(start: start + 300, minutes: 50, type: .traditionalStrengthTraining)]
        _ = try await phone.sync(to: atlas, account)
        #expect(atlas.rows.count == 2)
        #expect(atlas.rows.first { $0.id == lift.id }?.health == phone.workouts[0].hkUUID)
    }

    @Test("A run beside a lifting session stays separate, and climbing still joins its log")
    func sports() {
        let entry = { (type: String) in WorkoutImport.Logged(id: UUID(), type: type, start: start, end: start + 3600) }
        let run = HKWorkoutSummary.fixture(start: start + 600, type: .running)
        #expect(WorkoutImport.match(run, in: [entry("lift"), entry("climb")]) == nil)
        let logged = entry("run")
        #expect(WorkoutImport.match(run, in: [entry("lift"), logged]) == logged.id)
        #expect(WorkoutImport.match(.fixture(start: start, type: .traditionalStrengthTraining), in: [logged]) == nil)
        let climb = entry("climb")
        #expect(WorkoutImport.match(.fixture(start: start, type: .climbing), in: [climb]) == climb.id)
        #expect(WorkoutImport.match(.fixture(start: start + 3 * 3600, type: .climbing), in: [climb]) == nil)
    }

    // MARK: Requests

    @Test("Saved IDs are read page by page and only for this account")
    func pages() async throws {
        let server = StubServer(), account = UUID()
        defer { server.close() }
        let ids = (0..<1003).map { _ in UUID() }
        server.on("/workouts") { call in
            let start = Int(call.query["offset"] ?? "0") ?? 0
            let page = ids[start..<min(start + (Int(call.query["limit"] ?? "") ?? 0), ids.count)]
            return .json(200, "[" + page.map { #"{"apple_health_id":"\#($0.atlasId)"}"# }.joined(separator: ",") + "]")
        }
        let saved = try await HealthWorkoutLedger(supabase: server.client()).savedIDs(for: account)
        #expect(saved == Set(ids))
        let calls = server.calls(to: "/workouts")
        #expect(calls.count == 2)
        #expect(calls.allSatisfy { $0.query["user_id"] == "eq.\(account.atlasId)" && $0.query["order"] != nil })
    }

    @Test("A workout another device saved first counts as a duplicate")
    func conflict() async throws {
        let server = StubServer(), account = UUID()
        defer { server.close() }
        server.on("/workouts") { _ in .json(409, #"{"code":"23505","message":"duplicate key value"}"#) }
        let ledger = HealthWorkoutLedger(supabase: server.client())
        #expect(try await ledger.insert(.fixture(start: start, type: .running), for: account) == false)
        #expect(server.calls(to: "/run_details").isEmpty)
        server.on("/workouts") { _ in .json(500, #"{"code":"XX000","message":"failed"}"#) }
        await #expect(throws: (any Error).self) { _ = try await ledger.insert(.fixture(start: start), for: account) }
    }

    @Test("Joining a logged workout names the account and refuses one that is already linked")
    func link() async throws {
        let server = StubServer(), account = UUID(), logged = UUID()
        defer { server.close() }
        server.on("/workouts") { _ in .json(200, #"[{"id":"\#(logged.atlasId)"}]"#) }
        server.on("/run_details") { $0.method == "PATCH" ? .json(200, "[]") : .json(201, "") }
        let ledger = HealthWorkoutLedger(supabase: server.client())
        let run = HKWorkoutSummary.fixture(start: start, type: .running)
        try await ledger.link(run, to: logged, for: account)
        let patch = try #require(server.calls(to: "/workouts").first)
        #expect(patch.query["id"] == "eq.\(logged.atlasId)")
        #expect(patch.query["user_id"] == "eq.\(account.atlasId)")
        #expect(patch.query["apple_health_id"] == "is.NULL")
        #expect(patch.json["apple_health_id"] as? String == run.hkUUID.atlasId)
        let details = server.calls(to: "/run_details")
        #expect(details.map(\.method) == ["PATCH", "POST"])
        #expect((details[1].json["workout_id"] as? String)?.lowercased() == logged.atlasId)
        #expect((details[1].json["splits_json"] as? [[String: Any]])?.first?["paceSecPerKm"] as? Int == 300)
        #expect(details[0].json["id"] == nil && details[0].json["workout_id"] == nil)

        server.on("/workouts") { _ in .json(200, "[]") }
        await #expect(throws: HealthWorkoutLedger.Failure.self) { try await ledger.link(run, to: logged, for: account) }
    }
}

// MARK: - Fixtures

private extension HKWorkoutSummary {
    static func fixture(start: Date, minutes: Double = 50, type: HKWorkoutActivityType = .traditionalStrengthTraining) -> Self {
        .init(hkUUID: UUID(), workoutType: type, startDate: start, endDate: start + minutes * 60, durationSeconds: minutes * 60,
              activeCalories: 400, runDetails: type == .running
                ? .init(distanceKm: 10, avgPaceSecPerKm: 300, avgHeartRate: 150, maxHeartRate: 175, elevationGainM: 80,
                        splits: [.init(km: 1, paceSecPerKm: 300, heartRate: nil)]) : nil)
    }
}

@MainActor
private final class Phone: WorkoutImport.Source {
    var workouts: [HKWorkoutSummary] = []
    var locked = false
    var current: UUID?
    var progress: [UUID: WorkoutImport.Progress] = [:]
    var asked: [Date?] = []
    var batches: [Int] = []

    func workouts(since start: Date?) async throws -> [WorkoutImport.Item] {
        asked.append(start)
        if locked { throw HKError(.errorDatabaseInaccessible) }
        return workouts.filter { $0.startDate >= start ?? .distantPast }.map { .init(id: $0.hkUUID, start: $0.startDate) }
    }

    func details(for items: [WorkoutImport.Item]) async -> [HKWorkoutSummary] {
        batches.append(items.count)
        return items.compactMap { item in workouts.first { $0.hkUUID == item.id } }
    }

    func sync(to atlas: Records, _ account: UUID, report: (WorkoutImport.Outcome) -> Void = { _ in }) async throws -> WorkoutImport.Outcome {
        try await WorkoutImport(account: account, source: self, ledger: atlas,
                                isCurrent: { self.current == nil || self.current == account },
                                keep: { progress in
            // Store it as the app does, so a value that can't be decoded fails here.
            self.progress[account] = try? JSONDecoder().decode(WorkoutImport.Progress.self, from: JSONEncoder().encode(progress))
        }).run(from: progress[account] ?? .init(), report: report)
    }
}

/// Follows the server's rule of one row for each account and Health ID.
@MainActor
private final class Records: WorkoutImport.Ledger {
    struct Row {
        let id = UUID()
        let owner: UUID
        let type: String
        let start: Date
        let end: Date
        var health: UUID?
        var hasDetails = false
    }

    var rows: [Row] = []
    var refuses: Set<UUID> = []
    var listFails = false
    var matchFails = false
    var losesDetails = false
    var onInsert: () -> Void = {}

    func savedIDs(for account: UUID) async throws -> Set<UUID> {
        if listFails { throw URLError(.timedOut) }
        return Set(rows.filter { $0.owner == account }.compactMap(\.health))
    }

    func unlinked(from start: Date, to end: Date, for account: UUID) async throws -> [WorkoutImport.Logged] {
        if matchFails { throw URLError(.timedOut) }
        return rows.filter { $0.owner == account && $0.health == nil && $0.start >= start && $0.start <= end }
            .map { .init(id: $0.id, type: $0.type, start: $0.start, end: $0.end) }
    }

    func link(_ workout: HKWorkoutSummary, to logged: UUID, for account: UUID) async throws {
        let index = try #require(rows.firstIndex { $0.id == logged && $0.owner == account && $0.health == nil })
        rows[index].health = workout.hkUUID
        rows[index].hasDetails = workout.runDetails != nil
    }

    func insert(_ workout: HKWorkoutSummary, for account: UUID) async throws -> Bool {
        if refuses.contains(workout.hkUUID) { throw URLError(.networkConnectionLost) }
        guard !rows.contains(where: { $0.owner == account && $0.health == workout.hkUUID }) else { return false }
        rows.append(.init(owner: account, type: HealthBridge.category(of: workout.workoutType).type,
                          start: workout.startDate, end: workout.endDate, health: workout.hkUUID,
                          hasDetails: workout.runDetails != nil && !losesDetails))
        onInsert()
        if losesDetails { throw URLError(.networkConnectionLost) }
        return true
    }

    func complete(_ workout: HKWorkoutSummary, for account: UUID) async throws {
        let index = try #require(rows.firstIndex { $0.owner == account && $0.health == workout.hkUUID })
        rows[index].hasDetails = workout.runDetails != nil
    }
}
