import Foundation

/// Copies Apple Health workouts into one Atlas account.
/// History reads Health directly today, so no screen starts this import.
@MainActor
struct WorkoutImport {
    struct Item: Sendable, Equatable {
        let id: UUID
        let start: Date
    }

    struct Logged: Sendable, Equatable {
        let id: UUID
        let type: String
        let start: Date
        let end: Date
    }

    @MainActor
    protocol Source {
        /// Throws when Health can't be read. An empty result means there is nothing to import.
        func workouts(since start: Date?) async throws -> [Item]
        func details(for items: [Item]) async -> [HKWorkoutSummary]
    }

    @MainActor
    protocol Ledger {
        func savedIDs(for account: UUID) async throws -> Set<UUID>
        /// Workouts the athlete logged in Atlas that have no Health record yet.
        func unlinked(from start: Date, to end: Date, for account: UUID) async throws -> [Logged]
        func link(_ workout: HKWorkoutSummary, to logged: UUID, for account: UUID) async throws
        /// Returns false if another device saved the same workout first.
        func insert(_ workout: HKWorkoutSummary, for account: UUID) async throws -> Bool
        /// Adds run details to a workout that was saved without them.
        func complete(_ workout: HKWorkoutSummary, for account: UUID) async throws
    }

    /// What this device has already handled for one account.
    struct Progress: Codable, Equatable, Sendable {
        /// A watch can deliver a workout days after a newer one.
        static let overlap: TimeInterval = 7 * 24 * 60 * 60

        private(set) var through: Date?
        private(set) var settled: [UUID: Date] = [:]
        private(set) var failed: [UUID: Date] = [:]

        private var recent: Date? { through?.addingTimeInterval(-Self.overlap) }

        /// Nil asks for the full history.
        var since: Date? {
            guard let recent else { return nil }
            return min(recent, failed.values.min() ?? recent)
        }

        /// A settled workout stays settled after the athlete deletes it from Atlas.
        func needs(_ item: Item) -> Bool {
            if failed[item.id] != nil { return true }
            return settled[item.id] == nil && item.start >= recent ?? .distantPast
        }

        func isRetry(_ item: Item) -> Bool { failed[item.id] != nil }

        mutating func settle(_ item: Item) {
            failed[item.id] = nil
            settled[item.id] = item.start
        }

        mutating func fail(_ item: Item) {
            failed[item.id] = item.start
        }

        mutating func advance(to date: Date) {
            through = max(through ?? date, date)
            if let recent { settled = settled.filter { $0.value >= recent } }
        }
    }

    struct Outcome: Equatable, Sendable {
        var found = 0
        var processed = 0
        var saved = 0
        var failed = 0
        var duplicates = 0
    }

    static let batchSize = 20

    let account: UUID
    let source: any Source
    let ledger: any Ledger
    /// False once another account signs in or this one signs out.
    let isCurrent: () -> Bool
    let keep: (Progress) -> Void

    /// Works from oldest to newest, so an interrupted import resumes where it stopped.
    func run(from previous: Progress, report: (Outcome) -> Void = { _ in }) async throws -> Outcome {
        var progress = previous
        let items = try await source.workouts(since: progress.since)
            .filter(progress.needs)
            .sorted { $0.start < $1.start }
        var outcome = Outcome(found: items.count)
        guard !items.isEmpty else { return outcome }
        // Without this list every workout would look new, so an error here ends the import.
        var saved = try await ledger.savedIDs(for: account)
        report(outcome)

        for first in stride(from: 0, to: items.count, by: Self.batchSize) {
            let batch = items[first..<min(first + Self.batchSize, items.count)]
            let pending = batch.filter { !saved.contains($0.id) || progress.isRetry($0) }
            try check()
            for item in batch where !pending.contains(item) {
                progress.settle(item)
                outcome.processed += 1
                outcome.duplicates += 1
            }
            let details = pending.isEmpty ? [] : await source.details(for: Array(pending))
            let workouts = Dictionary(details.map { ($0.hkUUID, $0) }, uniquingKeysWith: { first, _ in first })
            var delivered = 0
            for item in pending {
                do {
                    try check()
                    guard let workout = workouts[item.id] else { throw CocoaError(.featureUnsupported) }
                    if try await save(workout, alreadySaved: saved.contains(item.id)) {
                        outcome.saved += 1
                    } else {
                        outcome.duplicates += 1
                    }
                    saved.insert(item.id)
                    progress.settle(item)
                    delivered += 1
                } catch is CancellationError {
                    keep(progress)
                    throw CancellationError()
                } catch {
                    progress.fail(item)
                    outcome.failed += 1
                    ErrorMonitoring.capture(error, feature: "health", operation: "import_healthkit_workout")
                }
                outcome.processed += 1
                report(outcome)
            }
            if let last = batch.last { progress.advance(to: last.start) }
            keep(progress)
            // Nothing got through, so the rest would fail too. The next import retries.
            if !pending.isEmpty && delivered == 0 { break }
        }
        return outcome
    }

    private func check() throws {
        try Task.checkCancellation()
        guard isCurrent() else { throw CancellationError() }
    }

    private func save(_ workout: HKWorkoutSummary, alreadySaved: Bool) async throws -> Bool {
        if alreadySaved {
            try await ledger.complete(workout, for: account)
            return true
        }
        // An athlete can start the log up to three hours before the watch.
        let logged = try await ledger.unlinked(from: workout.startDate.addingTimeInterval(-3 * 60 * 60),
                                               to: workout.endDate.addingTimeInterval(Self.margin), for: account)
        try check()
        if let match = Self.match(workout, in: logged) {
            try await ledger.link(workout, to: match, for: account)
            return true
        }
        return try await ledger.insert(workout, for: account)
    }

    private static let margin: TimeInterval = 15 * 60

    /// The closest logged workout of the same sport. A run next to a lifting
    /// session stays a separate workout.
    static func match(_ workout: HKWorkoutSummary, in logged: [Logged]) -> UUID? {
        let type = HealthBridge.category(of: workout.workoutType).type
        let distinct: Set = ["run", "swim"]
        return logged
            .filter { entry in
                let sameSport = distinct.contains(type) || distinct.contains(entry.type) ? entry.type == type : true
                return sameSport
                    && entry.start.addingTimeInterval(-2 * margin) <= workout.endDate
                    && entry.end.addingTimeInterval(2 * margin) >= workout.startDate
            }
            .min { distance($0, workout) < distance($1, workout) }?
            .id
    }

    private static func distance(_ entry: Logged, _ workout: HKWorkoutSummary) -> TimeInterval {
        abs(entry.start.timeIntervalSince(workout.startDate)) + abs(entry.end.timeIntervalSince(workout.endDate))
    }
}
