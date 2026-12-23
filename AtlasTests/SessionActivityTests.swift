import ActivityKit
import Foundation
import Testing
@testable import Atlas

/// Runs against the simulator's real Live Activities.
@MainActor
@Suite("F-378…F-387 one Live Activity for each session", .serialized)
struct SessionActivityTests {
    private typealias Card = Activity<WorkoutActivityAttributes>

    private func state(_ exercise: String, sets: Int = 0, climb: Bool = false) -> SessionActivity.State {
        .init(activityKind: climb ? "climb" : "workout", currentExercise: exercise, totalSets: sets, totalReps: sets * 5, setsCompleted: sets,
              totalSetsPlanned: 5, currentExerciseSets: [], exerciseLog: [])
    }

    private func cards(climbs: Bool = false) -> [Card] {
        Card.activities.filter { ($0.content.state.activityKind == "climb") == climbs && [.active, .stale].contains($0.activityState) }
    }

    /// The system answers a moment later.
    private func until(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(50)) }
        return condition()
    }

    @Test("A session starts one card, updates it, finds it again after a restart and ends it")
    func lifecycle() async throws {
        let workout = SessionActivity(climbs: false, lifetime: 4 * 3600), climb = SessionActivity(climbs: true, lifetime: 8 * 3600)
        workout.end()
        climb.end()
        try #require(await until { cards().isEmpty && cards(climbs: true).isEmpty })
        let start = Date.now.addingTimeInterval(-600)

        workout.show(state("Squat"), name: "Legs", startedAt: start)
        climb.show(state("", climb: true), name: "Climb", startedAt: start)
        try #require(cards().count == 1 && cards(climbs: true).count == 1)
        let first = cards()[0].id
        #expect(cards()[0].attributes.workoutName == "Legs")
        #expect(cards()[0].content.staleDate.map { abs($0.timeIntervalSince(start) - 4 * 3600) < 1 } == true)

        for sets in 1...5 { workout.show(state("Squat", sets: sets), name: "Legs", startedAt: start) }
        #expect(await until { cards().first?.content.state.totalSets == 5 })

        // A new object has no memory of the card, as after a restart.
        let restarted = SessionActivity(climbs: false, lifetime: 4 * 3600)
        restarted.show(state("Lunge", sets: 6), name: "Legs", startedAt: start)
        #expect(await until { cards().first?.content.state.currentExercise == "Lunge" })
        #expect(cards().map(\.id) == [first])

        let next = SessionActivity(climbs: false, lifetime: 4 * 3600)
        next.show(state("Row"), name: "Pull", startedAt: .now)
        #expect(await until { cards().map(\.attributes.workoutName) == ["Pull"] })

        next.end()
        #expect(await until { cards().isEmpty })
        #expect(cards(climbs: true).count == 1)
        climb.end()
        #expect(await until { cards(climbs: true).isEmpty })
    }
}
