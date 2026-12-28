import Foundation
@testable import Atlas

let me = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
let friend = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
let noon = at(2026, 12, 14, 12)

/// A clock that a test moves.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date
    init(_ date: Date = noon) { self.date = date }
    var now: Date { lock.withLock { date } }
    func move(_ seconds: TimeInterval) { lock.withLock { date += seconds } }
}

/// One signed-in account with its own folder and settings.
@MainActor
struct Rig {
    let backend = MemoryBackend()
    let clock = TestClock()
    let directory = FileManager.default.temporaryDirectory.appending(path: "stores-\(UUID().uuidString)")
    let defaults = UserDefaults(suiteName: "stores-\(UUID().uuidString)")!

    func stores(_ health: MemoryHealth = MemoryHealth(), account: UUID = me, weeklyTarget: Int = 4, calendar: Calendar = chicago) -> AthleteStores {
        let clock = clock
        return AthleteStores(account: account, backend: backend, health: health, directory: directory, defaults: defaults, calendar: calendar, weeklyTarget: { weeklyTarget }, now: { clock.now })
    }
}

/// Waits for work that a store does on its own, and gives up after two seconds.
@MainActor
func until(_ isDone: () -> Bool) async {
    for _ in 0..<400 where !isDone() { try? await Task.sleep(for: .milliseconds(5)) }
}

let squat = Tables.ExerciseRow(id: UUID(), name: "Back Squat", muscleGroup: "quads", category: "compound")

/// Squats once a week, two and a half kilograms more each time.
func seedSquats(_ backend: MemoryBackend, weeks: Int) async {
    await backend.seed("exercises", [squat])
    for week in 0..<weeks {
        let start = noon.addingTimeInterval(-Double(weeks - week) * 7 * 86_400), id = UUID()
        await backend.seed("workouts", [Tables.WorkoutRow(id: id, workoutType: "lift", title: "Legs", startedAt: start, durationSeconds: 3_600)], adding: ["user_id": me.uuidString])
        await backend.seed("workout_sets", (1...3).map {
            Tables.SetRow(id: UUID(), workoutId: id, exerciseId: squat.id, setNumber: $0, weightKg: 100 + Double(week) * 2.5, reps: 8, isWarmup: false, isEachHand: false, workouts: .init(startedAt: start))
        }, adding: ["user_id": me.uuidString])
    }
}
