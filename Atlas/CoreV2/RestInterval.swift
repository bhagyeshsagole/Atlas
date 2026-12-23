import Foundation

/// One rest between sets. It keeps the end time instead of a count, so it stays right while the app is
/// in the background, after a restart and when the screen redraws late.
struct RestInterval: Codable, Equatable {
    static let allowed = 5...3_600

    let startedAt: Date
    private(set) var endsAt: Date

    init(seconds: Int, now: Date = .now) {
        startedAt = now
        endsAt = now.addingTimeInterval(TimeInterval(Self.clamped(seconds)))
    }

    /// Whole seconds left. The last second shows 1, and 0 means the rest is over.
    func remaining(at now: Date = .now) -> Int { max(0, Int(endsAt.timeIntervalSince(now).rounded(.up))) }

    /// From 0 at the start to 1 at the end.
    func progress(at now: Date = .now) -> Double {
        min(1, max(0, now.timeIntervalSince(startedAt) / endsAt.timeIntervalSince(startedAt)))
    }

    func isRunning(at now: Date = .now) -> Bool { startedAt <= now && now < endsAt }

    /// Adds or removes time. Removing more than is left ends the rest now.
    mutating func adjust(by seconds: Int, now: Date = .now) {
        let total = endsAt.timeIntervalSince(startedAt) + TimeInterval(seconds)
        endsAt = max(now, startedAt.addingTimeInterval(min(total, TimeInterval(Self.allowed.upperBound))))
    }

    private static func clamped(_ seconds: Int) -> Int {
        min(max(seconds, allowed.lowerBound), allowed.upperBound)
    }
}

extension WorkoutLoggerService {
    /// The next exercise without a logged set, first below the current one and then from the top.
    var nextMovement: Exercise? {
        guard exercises.indices.contains(currentExerciseIndex) else { return nil }
        return (exercises[(currentExerciseIndex + 1)...] + exercises[..<currentExerciseIndex])
            .first { !$0.sets.contains(where: \.hasData) }?.exercise
    }

    /// Nil once the rest is over, so a finished rest can't come back with a restored session.
    var activeRest: RestInterval? { rest.flatMap { $0.isRunning() ? $0 : nil } }

    func startRest(seconds: Int, now: Date = .now) {
        rest = RestInterval(seconds: seconds, now: now)
        saveSnapshot()
    }

    func adjustRest(by seconds: Int, now: Date = .now) {
        rest?.adjust(by: seconds, now: now)
        saveSnapshot()
    }

    func skipRest() {
        rest = nil
        saveSnapshot()
    }
}
