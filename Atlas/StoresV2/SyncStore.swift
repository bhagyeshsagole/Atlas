import Foundation
import Observation

/// Sends saved rows to the server, now or when the connection returns. Screens read `waiting` and `refused`.
@MainActor @Observable
final class SyncStore {
    struct Refused: Equatable, Identifiable, Sendable {
        let id: UUID
        let table: String
    }

    /// Rows that are saved on this device and not on the server yet.
    private(set) var waiting = 0
    /// Rows the server turned down. The athlete can send them again. They stay on this device.
    private(set) var refused: [Refused] = []
    private(set) var isOffline = false
    /// The server is missing a table or a key. The rows wait until it has them.
    private(set) var isWaitingForServer = false

    let account: UUID
    private let backend: any AthleteBackend
    private let directory: URL
    private let now: @Sendable () -> Date
    private var queue: MutationQueue?
    /// Saves that came before the queue could be read, such as while the phone is locked.
    private var early: [MutationQueue.Item] = []
    private var handover: Task<Void, Never>?
    private var last: Task<Void, Never>?
    private var isDelivering = false
    /// The last copy of each row that was handed over, with a running number.
    private var handed: [String: (number: Int, payload: Data)] = [:]
    private(set) var mark = 0
    private var isClosed = false

    init(account: UUID, backend: any AthleteBackend, directory: URL, now: @escaping @Sendable () -> Date = { .now }) {
        self.account = account
        self.backend = backend
        self.directory = directory
        self.now = now
    }

    /// Saves a row on this device and sends it. Two quick saves of the same row become one.
    func send(_ write: RowWrite, key: String, needs: String? = nil) {
        guard let payload = try? RowCoder.encoder.encode(write) else { return }
        early.append(.init(id: UUID(), owner: account, kind: .saveRow, payload: payload, nextAttempt: now(), key: key, needs: needs))
        waiting += 1
        mark += 1
        handed[key] = (mark, payload)
        inOrder { await $0.deliver() }
    }

    func save<Row>(_ row: Row, in table: RemoteTable<Row>, id: some Hashable, needs: String? = nil) {
        guard let write = try? RowWrite.saving(row, in: table) else { return }
        send(write, key: "\(table.name)/\(id)", needs: needs)
    }

    /// Deletes a row. One that was never sent leaves the queue. Otherwise the server has to answer, because a delete is never repeated later.
    func delete<Row>(from table: RemoteTable<Row>, id: some Hashable, _ filters: [RowFilter]) async throws {
        await settle()
        let wasWaiting = try await queue?.withdraw("\(table.name)/\(id)") == true
        if wasWaiting { await count() }
        do {
            // An earlier copy can be on the server even when a newer one was still waiting.
            try await backend.delete(from: table, filters)
        } catch Problem.notDeployed where wasWaiting {
            // Without the table no copy was ever there.
        }
        handed["\(table.name)/\(id)"] = nil
    }

    /// Deletes a workout with everything that still waits for it. One that only this device has goes without a connection too.
    func delete(workout: UUID, onServer remove: () async throws -> Void) async throws {
        await settle()
        let table = Tables.workouts.name, key = "\(table)/\(workout)", isOnlyHere = await waitingIDs(table).contains("\(workout)")
        if isOnlyHere { try await queue?.withdrawAll(key) }
        do {
            // The answer to an earlier try can have been lost, so the server is asked in any case.
            try await remove()
        } catch where isOnlyHere {}
        if !isOnlyHere { try? await queue?.withdrawAll(key) }
        for id in handed.keys where id.hasSuffix("/\(workout)") { handed[id] = nil }
        await count()
    }

    /// Call it when the app becomes active or the connection returns.
    func resume() { inOrder { await $0.deliver(isRetry: true) } }

    func retry(_ id: UUID) {
        inOrder {
            try? await $0.queue?.retry(id, for: $0.account, at: $0.now())
            await $0.deliver()
        }
    }

    /// Gives up on a row that the server turned down. Ask first, because the entry is gone afterwards.
    func discard(_ id: UUID) {
        inOrder {
            let key = try? await $0.queue?.pending(for: $0.account).first { $0.id == id }?.key
            guard (try? await $0.queue?.discard(id)) != nil else { return }
            if let key { $0.handed[key] = nil }
            await $0.count()
        }
    }

    /// The server's rows with this device's own copies on top: the ones that still wait, and the ones handed over since `start`.
    /// Read `mark` before asking the server. Without this an entry would leave the screen until it has arrived.
    func merged<Row: Decodable, ID: Hashable>(_ server: [Row], _ table: String, since start: Int, by id: (Row) -> ID) async -> [Row] {
        var copies: [String: Data] = [:]
        for item in await unsent() where item.key?.hasPrefix(table + "/") == true { copies[item.key ?? ""] = item.payload }
        for (key, copy) in handed where copy.number > start && key.hasPrefix(table + "/") { copies[key] = copy.payload }
        let mine = copies.sorted { $0.key < $1.key }.compactMap { _, payload in
            (try? RowCoder.decoder.decode(RowWrite.self, from: payload)).flatMap { try? RowCoder.decoder.decode(Row.self, from: $0.json) }
        }
        guard !mine.isEmpty else { return server }
        let ids = Set(mine.map(id))
        return server.filter { !ids.contains(id($0)) } + mine
    }

    /// The athlete's cue for an exercise. A note that waits on this device is newer than the server's.
    func note(for exercise: UUID, server: [Tables.NoteRow]) async -> String? {
        await merged(server, "exercise_notes", since: 0) { $0.exerciseId }.first { $0.exerciseId == exercise }?.noteText
    }

    func saveNote(_ text: String, for exercise: UUID) {
        save(Tables.NoteRow(exerciseId: exercise, userId: account, noteText: text), in: Tables.notes, id: exercise)
    }

    /// The IDs in one table that still wait.
    func waitingIDs(_ table: String) async -> Set<String> {
        Set(await unsent().compactMap { $0.key }.filter { $0.hasPrefix(table + "/") }.map { String($0.dropFirst(table.count + 1)) })
    }

    private func unsent() async -> [MutationQueue.Item] { ((try? await open()?.pending(for: account)) ?? []) + early }

    /// Waits for the saves that were made before this call.
    func settle() async { await last?.value }

    /// After sign-out nothing more is sent. The rows stay for the next sign-in to this account.
    func close() { isClosed = true }

    private func inOrder(_ work: @escaping @MainActor (SyncStore) async -> Void) {
        last = Task { [weak self, last] in
            await last?.value
            if let self { await work(self) }
        }
    }

    private func open() async -> MutationQueue? {
        if queue == nil {
            do {
                queue = try MutationQueue(owner: account, directory: directory)
            } catch MutationQueue.Failure.corruptFile {
                queue = setAside()
            } catch is DecodingError {
                queue = setAside()
            } catch {}
        }
        guard let queue else { return nil }
        // Several callers can arrive at once. Only one hands the entries over, or each would take out an entry that the other one saved.
        while let handover { await handover.value }
        guard !early.isEmpty else { return queue }
        let work = Task {
            defer { handover = nil }
            while let item = early.first, (try? await queue.enqueue(item)) != nil { early.removeFirst() }
        }
        handover = work
        await work.value
        return queue
    }

    /// Keeps a damaged file for support and starts a new queue. Without this nothing would ever be sent again.
    private func setAside() -> MutationQueue? {
        let file = directory.appending(path: "AtlasPendingWrites/\(account.uuidString).json"), copy = file.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: copy)
        guard (try? FileManager.default.moveItem(at: file, to: copy)) != nil else { return nil }
        return try? MutationQueue(owner: account, directory: directory)
    }

    private func deliver(isRetry: Bool = false) async {
        guard !isDelivering, let queue = await open() else { return }
        isDelivering = true
        defer { isDelivering = false }
        var tried: Set<UUID> = [], busy = 0
        if isRetry { isWaitingForServer = false }
        while !isClosed, let item = try? await queue.claim(for: account, at: isRetry ? .distantFuture : now(), skipping: tried) {
            tried.insert(item.id)
            guard item.kind == .saveRow, let write = try? RowCoder.decoder.decode(RowWrite.self, from: item.payload) else {
                try? await queue.failed(item.id, transient: false, at: now())
                continue
            }
            do {
                try await backend.write(write)
                try? await queue.complete(item.id)
                isOffline = false
                busy = 0
            } catch {
                let problem = Problem(error) ?? .tryLater
                switch problem {
                case .offline, .signedOut:
                    isOffline = problem == .offline
                    try? await queue.postpone(item.id, until: now())
                    await count()
                    return
                case .notDeployed, .needsSetup:
                    isWaitingForServer = true
                    try? await queue.postpone(item.id, until: now().addingTimeInterval(3_600))
                case .tryLater:
                    // One row can fail on its own. A second in a row means the server is busy.
                    try? await queue.postpone(item.id, until: now().addingTimeInterval(60))
                    busy += 1
                    if busy > 1 { await count(); return }
                case .notAllowed, .unreadable, .other:
                    try? await queue.failed(item.id, transient: false, at: now())
                }
            }
        }
        await count()
    }

    private func count() async {
        guard let items = try? await queue?.pending(for: account) else { return }
        waiting = items.count + early.count
        refused = items.filter(\.requiresReview).map { item in
            Refused(id: item.id, table: (try? RowCoder.decoder.decode(RowWrite.self, from: item.payload))?.table ?? "")
        }
    }
}
