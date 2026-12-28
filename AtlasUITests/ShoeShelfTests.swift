import XCTest

/// Retiring a pair of shoes by drag, by swipe and by its button, on made-up runs.
@MainActor
final class ShoeShelfTests: XCTestCase {
    override func setUp() async throws { continueAfterFailure = false }

    private func open(_ scene: String = "marathonPrep") -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["--atlas-isolated-auth"]
        app.launchEnvironment["ATLAS_STAGE"] = "shoes"
        app.launchEnvironment["ATLAS_SCENE"] = scene
        app.launch()
        return app
    }

    private func pair(_ app: XCUIApplication) -> XCUIElement { app.staticTexts["Race pair"].firstMatch }
    private func isRetired(_ app: XCUIApplication) -> Bool { pair(app).frame.minY > app.staticTexts["Hall of Fame"].firstMatch.frame.maxY }

    private func waitUntil(_ isDone: @escaping () -> Bool, _ message: String) {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in MainActor.assumeIsolated { isDone() } }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [wait], timeout: 6), .completed, message)
    }

    func testDragAloneRetiresOnePairAndItsButtonBringsItBack() {
        let app = open()
        XCTAssertTrue(pair(app).waitForExistence(timeout: 15))
        XCTAssertFalse(isRetired(app))
        let shelf = app.staticTexts["Drag a pair here to retire it"].firstMatch
        XCTAssertTrue(shelf.isHittable)
        pair(app).press(forDuration: 1.1, thenDragTo: shelf, withVelocity: .slow, thenHoldForDuration: 0.4)
        waitUntil({ self.isRetired(app) }, "The drag didn’t retire the pair")
        XCTAssertFalse(app.staticTexts["Daily trainer"].firstMatch.frame.minY > app.staticTexts["Hall of Fame"].firstMatch.frame.maxY, "The other pair moved too")
        XCTAssertEqual(app.staticTexts.matching(identifier: "Race pair").count, 1)

        pair(app).tap()
        let back = app.buttons["Use again"].firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 4))
        if !back.isHittable { app.swipeUp() }
        back.tap()
        waitUntil({ !self.isRetired(app) }, "The pair didn’t come back")
    }

    func testSwipeRetiresAPair() {
        let app = open()
        XCTAssertTrue(pair(app).waitForExistence(timeout: 15))
        pair(app).swipeLeft()
        let retire = app.buttons["Retire pair"].firstMatch
        XCTAssertTrue(retire.waitForExistence(timeout: 4), "The swipe shows no action")
        retire.tap()
        waitUntil({ self.isRetired(app) }, "The swipe didn’t retire the pair")
    }
}
