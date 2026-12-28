import CryptoKit
import Foundation
import Observation

/// Keys that let an assistant outside the app, such as Claude, read this person's Atlas data. It can never change anything.
@MainActor @Observable
final class AssistantStore {
    typealias Key = Tables.AssistantKeyRow

    /// A key right after it was made. It is shown once, and only this object has it.
    struct Fresh: Equatable, Identifiable, Sendable { let id: UUID, name: String, secret: String }

    private(set) var keys = ViewState<[Key]>.loading
    private(set) var fresh: Fresh?
    private(set) var isWorking = false
    /// What went wrong with the last change. The list stays as it is.
    private(set) var problem: Problem?

    static let maximum = 5
    /// The server refuses a key that nobody used for this many days.
    static let idleDays = 90

    private let context: AthleteContext

    init(_ context: AthleteContext) { self.context = context }

    var canAdd: Bool { (keys.value?.count ?? 0) < Self.maximum }
    func isExpired(_ key: Key) -> Bool { (key.lastUsedAt ?? key.createdAt) <= context.daysAgo(Self.idleDays) }

    func load() async {
        do {
            let rows = try await context.backend.rows(Tables.assistantKeys, [context.mine])
            keys = rows.isEmpty ? .empty : .ready(rows)
        } catch {
            guard let problem = Problem(error) else { return }
            keys = problem == .offline ? .offline(keys.value) : .failed(problem)
        }
    }

    private struct NewKey: Encodable, Sendable {
        let id: UUID, name: String, hash: String, sharesHealth: Bool
        enum CodingKeys: String, CodingKey { case id, name, hash = "key_hash", sharesHealth = "shares_health" }
    }

    /// Makes the key on this phone. The server gets only its hash, so nobody there can read it.
    func makeKey(for name: String, sharesHealth: Bool) async {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !name.isEmpty else { return }
        let secret = Self.newSecret(), id = UUID()
        let isSaved = await change { backend in
            let row = NewKey(id: id, name: name, hash: Self.hash(secret), sharesHealth: sharesHealth)
            try await backend.write(RowWrite(table: Tables.assistantKeys.name, kind: .insert(on: nil), json: RowCoder.encoder.encode(row)))
        }
        if isSaved { fresh = Fresh(id: id, name: name, secret: secret) }
    }

    func forgetSecret() { fresh = nil }

    func share(health isShared: Bool, with key: Key) async {
        await change { try await $0.change(Tables.assistantKeys, ["shares_health": isShared ? "true" : "false"], [.equals("id", key.id)]) }
    }

    /// Ends the access at once.
    func remove(_ key: Key) async {
        await change { try await $0.delete(from: Tables.assistantKeys, [.equals("id", key.id)]) }
    }

    /// False when it didn't work, or when another change is still on its way.
    @discardableResult private func change(_ work: (any AthleteBackend) async throws -> Void) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        do {
            try await work(context.backend)
            problem = nil
        } catch { problem = Problem(error) ?? .tryLater }
        await load()
        return problem == nil
    }

    nonisolated static func newSecret() -> String {
        let bytes = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        return "atlas_" + bytes.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }

    nonisolated static func hash(_ secret: String) -> String {
        SHA256.hash(data: Data(secret.utf8)).map { byte in byte < 16 ? "0" + String(byte, radix: 16) : String(byte, radix: 16) }.joined()
    }
}
