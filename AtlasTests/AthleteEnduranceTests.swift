#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteEnduranceTests: XCTestCase {
    func testTimeEntry() {
        XCTAssertEqual("3:20:15".trainingSeconds, 12015)
        XCTAssertEqual("25:00".trainingSeconds, 1500)
        XCTAssertEqual("32.5".trainingSeconds, 32.5)
        for invalid in ["4:60", ":", "", "0", "-1", "2:3:", "1:60:01", "1e100"] {
            XCTAssertNil(invalid.trainingSeconds)
        }
    }

    func testPlansStaySeparate() async throws {
        let now = PreviewScene.noon
        let run = await PreviewScene.marathonPrep.stores()
        let swim = await PreviewScene.swimmer.stores()
        let tri = await PreviewScene.halfTriathlon.stores()
        let first = await PreviewScene.dayOne.stores()
        defer { run.close(); swim.close(); tri.close(); first.close() }
        let race = try XCTUnwrap(tri.endurance.nextRace?.race)
        let plan = try XCTUnwrap(tri.endurance.budget(for: race))
        let fuel = try XCTUnwrap(tri.endurance.fuel(for: race))
        let list = tri.endurance.checklist(for: race)
        let tests = swim.endurance.swimTests
        for dark in [true, false] {
            try await render("athlete-run", dark: dark) { RunPage(stores: run, now: now) }
            try await render("athlete-tools", dark: dark) { RunTools(distance: .run5k) }
            try await render("athlete-shoes", dark: dark) { ShoePage(stores: run) }
            try await render("athlete-swim", dark: dark) { SwimPage(stores: swim) }
            try await render("athlete-season", dark: dark) { SeasonPage(stores: tri, now: now) }
            try await render("athlete-race", dark: dark) { RacePage(stores: tri, id: race.id) }
            try await render("athlete-legs", dark: dark) { LegPlanner(store: tri.endurance, race: race, plan: plan) }
            try await render("athlete-race-fuel", dark: dark) { FuelPlanner(store: tri.endurance, race: race, plan: fuel) }
            try await render("athlete-pack", dark: dark) { RacePage(stores: tri, id: race.id, checklist: true) }
            try await render("athlete-gear", dark: dark) { GearPage(stores: tri) }
            try await render("athlete-brick", dark: dark) { BrickPage(stores: tri) }
        }
        try await render("athlete-run-new", dark: true) { RunPage(stores: first, now: now) }
        try await render("athlete-swim-new", dark: false) { SwimPage(stores: first) }
        try await render("athlete-run-AX5", dark: true, size: .accessibility5) { RunPage(stores: run, now: now) }
        try await render("athlete-swim-XXXL", dark: false, size: .xxxLarge) { SwimPage(stores: swim) }
        XCTAssertEqual(tri.endurance.budget(for: race), plan)
        XCTAssertEqual(tri.endurance.checklist(for: race), list)
        XCTAssertEqual(tri.endurance.fuel(for: race), fuel)
        XCTAssertEqual(swim.endurance.swimTests, tests)
        swim.endurance.course = .scy
        XCTAssertTrue(swim.endurance.swimTests.allSatisfy { $0.courseUsed == .scy })
        swim.endurance.course = .scm
        XCTAssertEqual(swim.endurance.swimTests, tests)
    }
}
#endif
