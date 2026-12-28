import XCTest

/// The local sign-in server has no account history, nutrition or friends endpoint.
/// Its failures must never become a setup prompt or an empty calendar.
@MainActor
final class LaunchGateLoadTests: XCTestCase {
    func testUnavailableAccountDataKeepsEveryTabReachable() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        try enter(app)
        for title in ["Today", "Goals", "Progress"] { XCTAssertTrue(app.buttons[title].firstMatch.waitForExistence(timeout: 8), title) }

        // The five earlier tabs are pages now. Each one says that it couldn't load and offers to try again.
        open("today.food", as: "food", in: app)
        open("today.friends", as: "friends", in: app)
        XCTAssertFalse(app.staticTexts["No friends yet"].exists)
        show("Progress", in: app)
        open("progress.history", as: "history", in: app)
        open("progress.calendar", as: "statistics", in: app)
        XCTAssertFalse(app.staticTexts["Rest day"].exists)
        show("Goals", in: app)
        capture("offline-goals")
        show("Today", in: app)
    }

    /// Adding still works without a server: tap a corner of the pentagon, write a line, and see what Atlas understood.
    func testAddingStartsFromAPartOfThePentagon() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        try enter(app)
        let part = app.buttons["day.energy"]
        XCTAssertTrue(part.waitForExistence(timeout: 8))
        part.tap()
        XCTAssertTrue(app.descendants(matching: .any)["day.panel"].firstMatch.waitForExistence(timeout: 4))
        capture("panel")
        let write = app.buttons["day.action.Type or dictate"]
        // The smaller choices stand in a row that slides sideways. Scrolling the page would put the panel away.
        let choices = app.scrollViews.containing(.button, identifier: "day.action.Photo").allElementsBoundByIndex.min { $0.frame.height < $1.frame.height }
        for _ in 0..<5 where !write.isHittable { try XCTUnwrap(choices).swipeLeft() }
        write.tap()
        let input = app.textFields["quick.text"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("water 300 ml")
        XCTAssertTrue(app.buttons["Save 300 ml of water"].waitForExistence(timeout: 4))
        capture("quick-log")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["today.calendar"].waitForExistence(timeout: 4))
    }

    private func enter(_ app: XCUIApplication) throws {
        try LocalEntry.signIn(app)
        let skip = app.buttons["health.skip"]
        LocalEntry.reveal(skip, in: app)
        skip.tap()
        LocalEntry.passAbout(app)
        XCTAssertTrue(app.staticTexts["Atlas alerts"].waitForExistence(timeout: 6))
        let last = app.buttons["notifications.continue"].exists
            ? app.buttons["notifications.continue"] : app.buttons["notifications.skip"]
        LocalEntry.reveal(last, in: app)
        last.tap()
        let intro = app.buttons["showcase.skip"]
        XCTAssertTrue(intro.waitForExistence(timeout: 8))
        intro.tap()
        LocalEntry.closeNews(app)
    }

    /// The tab bar shrinks to one icon while someone scrolls down, and comes back on the way up.
    private func show(_ title: String, in app: XCUIApplication) {
        let tab = app.buttons[title].firstMatch
        for _ in 0..<4 where !tab.exists || !tab.isHittable { app.swipeDown() }
        XCTAssertTrue(tab.isHittable, title)
        tab.tap()
    }

    private func open(_ id: String, as name: String, in app: XCUIApplication) {
        let link = app.buttons[id].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 8), name)
        LocalEntry.reveal(link, in: app)
        link.tap()
        let offers = app.buttons["Try again"].firstMatch.waitForExistence(timeout: 8)
        capture("offline-" + name)
        XCTAssertTrue(offers, name)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(link.waitForExistence(timeout: 6), name)
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
