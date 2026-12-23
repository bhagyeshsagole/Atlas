import Foundation

/// One owner per repository. Identical reads share work, but each consumer can cancel independently.
actor ReadCoordinator<Key: Hashable & Sendable, Value: Sendable> {
    private struct Flight {
        let id: UUID
        let work: Task<Void, Never>
        var waiters: [UUID: CheckedContinuation<Value, Error>]
    }

    private var owner: UUID?
    private var flights: [Key: Flight] = [:]

    func activate(_ account: UUID?) {
        guard owner != account else { return }
        owner = account
        let previous = flights.values
        flights.removeAll()
        for flight in previous {
            flight.work.cancel()
            for waiter in flight.waiters.values { waiter.resume(throwing: CancellationError()) }
        }
    }

    func read(_ key: Key, for account: UUID, load: @escaping @Sendable () async throws -> Value) async throws -> Value {
        try Task.checkCancellation()
        guard owner == account else { throw CancellationError() }
        let waiter = UUID()
        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, Error>) in
                if flights[key] != nil {
                    flights[key]?.waiters[waiter] = continuation
                    return
                }
                let id = UUID()
                let work = Task {
                    do {
                        try Task.checkCancellation()
                        let value = try await load()
                        finish(key, id: id, result: .success(value))
                    } catch {
                        finish(key, id: id, result: .failure(error))
                    }
                }
                flights[key] = Flight(id: id, work: work, waiters: [waiter: continuation])
            }
        } onCancel: {
            Task { await self.cancel(key, waiter: waiter) }
        }
        try Task.checkCancellation()
        guard account == owner else { throw CancellationError() }
        return result
    }

    func subscriberCount(for key: Key) -> Int {
        flights[key]?.waiters.count ?? 0
    }

    private func finish(_ key: Key, id: UUID, result: Result<Value, Error>) {
        guard flights[key]?.id == id, let flight = flights.removeValue(forKey: key) else { return }
        for waiter in flight.waiters.values { waiter.resume(with: result) }
    }

    private func cancel(_ key: Key, waiter: UUID) {
        guard let consumer = flights[key]?.waiters.removeValue(forKey: waiter) else { return }
        consumer.resume(throwing: CancellationError())
        if flights[key]?.waiters.isEmpty == true {
            flights.removeValue(forKey: key)?.work.cancel()
        }
    }
}
