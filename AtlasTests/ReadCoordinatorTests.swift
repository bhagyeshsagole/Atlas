import Foundation
import Testing
@testable import Atlas

struct ReadCoordinatorTests {
    private typealias Reads = ReadCoordinator<String, Int>
    private actor Counter {
        var value = 0
        func increment() { value += 1 }
    }

    private func waitFor(_ count: Int, on reads: Reads) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while await reads.subscriberCount(for: "today") != count, .now < deadline {
            await Task.yield()
        }
        try #require(await reads.subscriberCount(for: "today") == count)
    }

    @Test func sharedRead() async throws {
        let reads = Reads(), account = UUID(), calls = Counter()
        await reads.activate(account)
        let (stream, continuation) = AsyncStream<Int>.makeStream()
        defer { continuation.finish() }
        let load: @Sendable () async throws -> Int = {
            await calls.increment()
            for await item in stream { return item }
            throw CancellationError()
        }
        let first = Task { try await reads.read("today", for: account, load: load) }
        let second = Task { try await reads.read("today", for: account, load: load) }
        try await waitFor(2, on: reads)
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        continuation.yield(42)
        #expect(try await second.value == 42)
        #expect(await calls.value == 1)
        #expect(await reads.subscriberCount(for: "today") == 0)
    }

    @Test func accountSwitch() async throws {
        let reads = Reads(), a = UUID(), b = UUID()
        await reads.activate(a)
        let pending = Task {
            try await reads.read("today", for: a) {
                try? await Task.sleep(for: .seconds(5))
                return 1
            }
        }
        try await waitFor(1, on: reads)
        await reads.activate(b)
        await #expect(throws: CancellationError.self) { try await pending.value }
        await #expect(throws: CancellationError.self) { try await reads.read("today", for: a) { 1 } }
        #expect(try await reads.read("today", for: b) { 2 } == 2)
        await reads.activate(nil)
        await #expect(throws: CancellationError.self) { try await reads.read("today", for: b) { 2 } }
    }

    @Test func failureAllowsRetry() async throws {
        let reads = Reads(), account = UUID()
        await reads.activate(account)
        await #expect(throws: URLError.self) {
            try await reads.read("today", for: account) { throw URLError(.timedOut) }
        }
        #expect(try await reads.read("today", for: account) { 7 } == 7)
    }
}
