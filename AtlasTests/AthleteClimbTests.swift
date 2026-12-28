#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteClimbTests: XCTestCase {
    func testClimbingPages() async throws {
        let stores = await PreviewScene.multiSport.stores()
        defer { stores.close() }
        let project = try XCTUnwrap(stores.climbing.projects.first?.project)
        let logger = ClimbingLoggerService()
        let clock = IntervalClock(.maxHangs, startedAt: Date.now.addingTimeInterval(-16))
        let moment = try XCTUnwrap(clock.moment(at: .now))
        XCTAssertEqual(moment.phase.kind, .work)
        for dark in [true, false] {
            try await render("athlete-vital-grade", dark: dark) { GradePage(stores: stores) }
            try await render("athlete-project", dark: dark) { ProjectShelf(stores: stores, requested: project.id) }
            try await render("athlete-project-edit", dark: dark) { ProjectEditor(stores: stores, project: project) }
            try await render("athlete-crag", dark: dark) { CragPage(store: stores.climbing, place: "") }
            try await render("athlete-hang", dark: dark) { HangPage(stores: stores) }
            let fresh = IntervalClock(.maxHangs, startedAt: Date.now.addingTimeInterval(-16))
            let instant = try XCTUnwrap(fresh.moment(at: .now))
            try await render("athlete-hang-work", dark: dark) { HangDial(moment: instant) }
            try await render("athlete-hands", dark: dark) { HandCheckPage(store: stores.climbing) }
            try await render("athlete-burns", dark: dark) {
                BurnControls(stores: stores, logger: logger, grade: project.grade, color: nil, fields: .constant([:])) {}
            }
        }
        try await render("athlete-grade-AX5", dark: false, size: .accessibility5) {
            GradePage(stores: stores)
        }
        XCTAssertTrue(logger.climbs.isEmpty)
        XCTAssertNil(stores.climbing.clock)
    }

    func testNoClimbsAndWeatherWithoutSetup() async throws {
        let stores = await PreviewScene.dayOne.stores()
        defer { stores.close() }
        try await render("athlete-grade-empty", dark: true) { GradePage(stores: stores) }
        try await render("athlete-project-empty", dark: true) { ProjectShelf(stores: stores) }
        if case .failure(.needsSetup) = await stores.climbing.conditions(at: "Test") {} else {
            XCTFail("A preview must never request remote weather")
        }
        XCTAssertTrue(stores.climbing.cragNotes.isEmpty)
    }

    func testSkippedHangsAndBurnIdentity() {
        let start = Date.now
        var clock = IntervalClock(.maxHangs, startedAt: start)
        clock.skip(at: start)
        clock.skip(at: start)
        let sets = HangPage.completed(clock, grip: .pinch, edge: 18, addedKg: 0)
        XCTAssertEqual(sets.count, 4)
        XCTAssertEqual(sets.map(\.seconds).reduce(0, +), clock.worked(at: .distantFuture))
        let attempt = ClimbAttempt(gradeSystem: .vScale, grade: "V1", attempts: 1, result: .flash)
        let fields = ClimbFields(outcome: .onsight, place: .outdoor, project: UUID())
        let row = fields.write(attempt, workout: UUID(), account: UUID())
        XCTAssertEqual(row.id, attempt.id)
        XCTAssertEqual(row.projectId, fields.project)
        XCTAssertEqual(row.outcome, "onsight")
        XCTAssertEqual(row.result, "flash")
        XCTAssertEqual(row.place, "outdoor")
    }
}
#endif
