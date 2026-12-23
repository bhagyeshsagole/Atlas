import Foundation

/// One stretch hold. It keeps dates instead of a count, so it goes on in the background and after a restart.
struct HoldTimer: Codable, Equatable {
    static let allowed = 5...300
    static let standard = 30

    /// The planned length.
    private(set) var seconds: Int
    /// What was held before the last pause.
    private var held: TimeInterval = 0
    private var resumedAt: Date?

    init(seconds: Int = standard) { self.seconds = Self.clamped(seconds) }

    private func held(at now: Date) -> TimeInterval {
        min(TimeInterval(seconds), held + max(0, resumedAt.map(now.timeIntervalSince) ?? 0))
    }

    /// Whole seconds left. The last second shows 1, and 0 means the hold is done.
    func remaining(at now: Date = .now) -> Int { Int((TimeInterval(seconds) - held(at: now)).rounded(.up)) }
    func isDone(at now: Date = .now) -> Bool { held(at: now) >= TimeInterval(seconds) }
    func isRunning(at now: Date = .now) -> Bool { resumedAt != nil && !isDone(at: now) }
    /// From 0 at the start to 1 at the end.
    func progress(at now: Date = .now) -> Double { held(at: now) / TimeInterval(seconds) }
    /// When a running hold ends, for a sound or a haptic.
    func endsAt(now: Date = .now) -> Date? { isRunning(at: now) ? now.addingTimeInterval(TimeInterval(seconds) - held(at: now)) : nil }

    /// Starts, pauses or continues. A hold that is done goes back to the start and waits.
    mutating func toggle(now: Date = .now) {
        if isDone(at: now) {
            held = 0
            resumedAt = nil
        } else if resumedAt == nil {
            resumedAt = now
        } else {
            pause(now: now)
        }
    }

    mutating func pause(now: Date = .now) {
        held = held(at: now)
        resumedAt = nil
    }

    /// Adds or removes planned time. A hold that is done stays done.
    mutating func adjust(by delta: Int, now: Date = .now) {
        let wasDone = isDone(at: now)
        seconds = Self.clamped(seconds + delta)
        if wasDone { held = TimeInterval(seconds) }
    }

    /// The seconds to save. A hold that was never started counts with its planned length, because an athlete can
    /// stretch without the timer.
    func recorded(at now: Date = .now) -> Int {
        let held = Int(held(at: now))
        return held == 0 ? seconds : held
    }

    private static func clamped(_ seconds: Int) -> Int { min(max(seconds, allowed.lowerBound), allowed.upperBound) }
}

extension WorkoutLoggerService {
    /// The hold for a set of a stretching session. A new one takes its length from the set.
    func hold(for set: LoggedSet) -> HoldTimer {
        holds[set.id] ?? HoldTimer(seconds: set.reps.flatMap { $0 > 0 ? $0 : nil } ?? HoldTimer.standard)
    }

    func toggleHold(for set: LoggedSet, now: Date = .now) {
        var hold = hold(for: set)
        hold.toggle(now: now)
        holds[set.id] = hold
        saveSnapshot()
    }

    func adjustHold(for set: LoggedSet, by seconds: Int, now: Date = .now) {
        var hold = hold(for: set)
        hold.adjust(by: seconds, now: now)
        holds[set.id] = hold
        saveSnapshot()
    }

    /// Stops the timers and writes the held seconds into the sets. A stretch keeps them where a lift has its repetitions.
    func recordHolds(now: Date = .now) {
        guard workoutType == "stretch" else { return }
        for id in holds.keys { holds[id]?.pause(now: now) }
        for exercise in exercises {
            for index in exercise.sets.indices {
                exercise.sets[index].repsText = String(hold(for: exercise.sets[index]).recorded(at: now))
            }
        }
    }
}
