import Foundation
import Testing
@testable import Atlas

struct MutationQueueTests {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let owner = UUID()
    let now = Date(timeIntervalSince1970: 100)

    private func entry(_ id: UUID = UUID()) -> MutationQueue.Item {
        .init(id: id, owner: owner, kind: .saveMeal, payload: Data([1, 2, 3]), nextAttempt: now)
    }

    @Test func accountAndReceipt() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = try MutationQueue(owner: owner, directory: directory)
        let item = entry()
        try await queue.enqueue(item)
        try await queue.enqueue(item)
        let other = UUID()
        await #expect(throws: MutationQueue.Failure.self) { try await queue.claim(for: other, at: now) }
        #expect(try await queue.claim(for: owner, at: now) == item)
        #expect(try await queue.claim(for: owner, at: now) == nil)
        await #expect(throws: MutationQueue.Failure.self) { try await queue.complete(UUID()) }
        try await queue.complete(item.id)
        #expect(try await queue.pending(for: owner).isEmpty)
    }

    @Test func retryAfterRelaunch() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = try MutationQueue(owner: owner, directory: directory)
        let item = entry()
        try await queue.enqueue(item)
        _ = try await queue.claim(for: owner, at: now)
        try await queue.failed(item.id, transient: true, at: now)
        let restored = try MutationQueue(owner: owner, directory: directory)
        #expect(try await restored.claim(for: owner, at: now) == nil)
        #expect(try await restored.claim(for: owner, at: now.addingTimeInterval(5))?.id == item.id)
        try await restored.failed(item.id, transient: false, at: now)
        #expect(try await restored.claim(for: owner, at: .distantFuture) == nil)
        try await restored.retry(item.id, for: owner, at: now)
        #expect(try await restored.claim(for: owner, at: now)?.id == item.id)
        let other = UUID()
        let unrelated = try MutationQueue(owner: other, directory: directory)
        #expect(try await unrelated.pending(for: other).isEmpty)
    }

    @Test func neverOverwriteCorruptData() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let queue = try MutationQueue(owner: owner, directory: directory)
        try await queue.enqueue(entry())
        let file = directory.appending(path: "AtlasPendingWrites/"+owner.uuidString+".json")
        let broken = Data("bad data".utf8)
        try broken.write(to: file)
        #expect(throws: DecodingError.self) { try MutationQueue(owner: owner, directory: directory) }
        #expect(try Data(contentsOf: file) == broken)
    }
}
