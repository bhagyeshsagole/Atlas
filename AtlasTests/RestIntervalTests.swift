import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-111 to F-118 rest between sets")
struct RestIntervalTests {
    private let start = Date(timeIntervalSince1970: 1_780_000_000)

    @Test("The count comes from the end time, and the last second shows 1")
    func count() {
        let rest = RestInterval(seconds: 90, now: start)
        #expect(rest.remaining(at: start) == 90 && rest.progress(at: start) == 0)
        #expect(rest.remaining(at: start + 30) == 60 && rest.remaining(at: start + 89.2) == 1)
        #expect(rest.isRunning(at: start + 89.9) && !rest.isRunning(at: start + 90))
        #expect(rest.remaining(at: start + 3_600) == 0 && rest.progress(at: start + 3_600) == 1)
        // The clock can move back when the time zone or the network time changes.
        #expect(!rest.isRunning(at: start - 60) && rest.progress(at: start - 60) == 0)
    }

    @Test("Time can be added and removed within the limits")
    func adjust() {
        var rest = RestInterval(seconds: 60, now: start)
        rest.adjust(by: 30, now: start + 50)
        #expect(rest.remaining(at: start + 50) == 40)
        rest.adjust(by: -120, now: start + 50)
        #expect(rest.remaining(at: start + 50) == 0 && !rest.isRunning(at: start + 50))
        rest.adjust(by: 1_000_000, now: start + 50)
        #expect(rest.remaining(at: start) == 3_600)
        #expect(RestInterval(seconds: -5, now: start).remaining(at: start) == 5)
        #expect(RestInterval(seconds: .max, now: start).remaining(at: start) == 3_600)
    }

    @Test("A session keeps a running rest, and drops a finished one")
    func restored() throws {
        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift")
        var saves = 0
        logger.onSnapshot = { saves += 1 }
        logger.startRest(seconds: 120)
        let data = try JSONEncoder().encode(logger.snapshot)
        let next = WorkoutLoggerService(name: "Push", workoutType: "lift")
        next.restore(try JSONDecoder().decode(SessionSnapshot.self, from: data))
        #expect(next.activeRest?.endsAt == logger.rest?.endsAt)

        logger.skipRest()
        #expect(logger.activeRest == nil && logger.snapshot.rest == nil && saves == 2)
        logger.startRest(seconds: 60, now: .now - 600)
        #expect(logger.activeRest == nil && logger.snapshot.rest == nil)
        // Written by the version in the App Store.
        let old = try JSONDecoder().decode(SessionSnapshot.self, from: Data(#"{"exercises":[],"currentExerciseIndex":0}"#.utf8))
        #expect(old.rest == nil)
    }

    @Test("The next movement is the next exercise without a set")
    func movement() {
        let logger = WorkoutLoggerService(name: "Push", workoutType: "lift")
        #expect(logger.nextMovement == nil)
        logger.exercises = ["Bench", "Press", "Dip"].map {
            LoggedExercise(exercise: Exercise(id: UUID(), name: $0, muscle_group: "chest", category: "barbell", is_default: true, created_by: nil), prefillSets: [])
        }
        func log(_ index: Int) {
            logger.exercises[index].sets = [LoggedSet(id: UUID(), weightText: "100", repsText: "5", isWarmup: false, isEachHand: false)]
        }
        log(0)
        #expect(logger.nextMovement?.name == "Press")
        log(1)
        #expect(logger.nextMovement?.name == "Dip")
        logger.currentExerciseIndex = 2
        #expect(logger.nextMovement == nil)
        logger.exercises[0].sets = []
        #expect(logger.nextMovement?.name == "Bench")
    }
}
