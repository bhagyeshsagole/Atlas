#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteStrengthTests: XCTestCase {
    func testStrengthScreens() async throws {
        let stores = await PreviewScene.multiSport.stores()
        defer { stores.close() }
        let store = stores.strength
        let bench = PreviewScene.bench.id
        let plan = store.plan(for: bench)
        let next = try XCTUnwrap(plan.next)
        let sheet = store.printSheet("Strength", exercises: [(bench, plan.last.count)])
        XCTAssertFalse(sheet.isEmpty)
        let count = stores.history.current.sets.count
        for dark in [true, false] {
            try await render("athlete-strength", dark: dark) { StrengthPage(stores: stores) }
            try await render("athlete-vital-strength-record", dark: dark) { LiftProgress(stores: stores, id: bench) }
            try await render("athlete-plates", dark: dark) { RackCalculator(store: store, kg: next.kg, previous: plan.last.first?.kg) }
            try await render("athlete-gym", dark: dark) { GymSettings(store: store) }
            try await render("athlete-targets", dark: dark) { LiftTarget(store: store, plan: plan) }
            try await render("athlete-muscles", dark: dark) { MuscleWeekPage(stores: stores, now: PreviewScene.noon) }
            try await render("athlete-paper", dark: dark) { PrintPreview(sheet: sheet) }
        }
        try await render("athlete-plates-AX5", dark: true, size: .accessibility5) { RackCalculator(store: store, kg: next.kg) }
        try await render("athlete-targets-XXXL", dark: false, size: .xxxLarge) { LiftTarget(store: store, plan: plan) }
        XCTAssertEqual(count, stores.history.current.sets.count)
    }

    func testSetReviewAndIdentity() async throws {
        let stores = await PreviewScene.multiSport.stores()
        defer { stores.close() }
        let bench = PreviewScene.bench
        let logger = WorkoutLoggerService(name: "Strength", workoutType: "lift")
        let entry = LoggedExercise(exercise: Exercise(id: bench.id, name: bench.name, muscle_group: bench.muscleGroup,
                                                     category: bench.category, is_default: true, created_by: nil), prefillSets: [])
        logger.exercises = [entry]
        let set = LoggedSet(id: UUID(), weightText: "65.5", repsText: "6", isWarmup: false, isEachHand: false)
        let info = SetDetails(kind: .cluster, load: .added, side: .left, rir: 2, tempo: Tempo("3-1-1-0"))
        let row = info.row(for: set, workout: logger.entityIdentifier, exercise: bench.id, number: 1)
        XCTAssertEqual(row.id, set.id)
        XCTAssertEqual(row.workoutId, logger.entityIdentifier)
        XCTAssertEqual(row.tempo, "3-1-1-0")
        XCTAssertEqual(row.setKind, "cluster")
        XCTAssertEqual(row.weightLb, 65.5)
        XCTAssertEqual(row.side, "left")
        let plan = stores.strength.plan(for: bench.id)
        for dark in [true, false] {
            try await render("athlete-lift-next", dark: dark) {
                LiftSessionTools(stores: stores, logger: logger, exercise: entry, details: .constant([:]))
            }
            try await render("athlete-lift-reps", dark: dark) {
                SetEditor(stores: stores, logger: logger, exercise: entry, details: .constant([:]), target: plan.next)
            }
            try await render("athlete-lift-edit", dark: dark) {
                SetEditor(stores: stores, logger: logger, exercise: entry, details: .constant([set.id: info]), set: set)
            }
            try await render("athlete-lift-shorten", dark: dark) { RemainingPlan(stores: stores, logger: logger) }
        }
        XCTAssertTrue(entry.sets.isEmpty)
    }

    func testFirstSessionHasNoRecommendation() async throws {
        let stores = await PreviewScene.dayOne.stores()
        defer { stores.close() }
        XCTAssertNil(stores.strength.plan(for: PreviewScene.bench.id).next)
        try await render("athlete-lift-first", dark: true) { StrengthPage(stores: stores) }
        try await render("athlete-muscles-first", dark: true) { MuscleWeekPage(stores: stores) }
    }
}
#endif
