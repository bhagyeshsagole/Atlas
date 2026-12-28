import XCTest

@MainActor
final class LaunchGateParityTests: XCTestCase {
    func testFreshLaunchKeepsAccountContentClosed() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let appearance = device.appearance
        defer {
            app.terminate()
            device.appearance = appearance
        }
        app.launchArguments = ["--atlas-isolated-auth"]
        for style in [XCUIDevice.Appearance.light, .dark] {
            device.appearance = style
            app.launch()
            assertWelcome(app)
            capture(style == .light ? "welcome-light" : "welcome-dark")
            app.terminate()
        }
    }

    /// Real sign-in, two consent decisions and a second process reading the
    /// isolated simulator Keychain. The final launch removes that test record.
    func testOnlyCompletedEntryOpensHomeAndReturnSkipsBothPrimers() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let reset = XCUIApplication()
        reset.launchArguments = ["--atlas-isolated-auth"]
        reset.launch()
        assertWelcome(reset)
        reset.terminate()
        defer {
            app.terminate()
            reset.launch()
            assertWelcome(reset)
            reset.terminate()
        }

        app.launchArguments = ["--atlas-persistent-auth"]
        try LocalEntry.signIn(app)
        XCTAssertFalse(app.buttons["Settings"].exists)
        let skip = app.buttons["health.skip"]
        LocalEntry.reveal(skip, in: app)
        skip.tap()
        LocalEntry.passAbout(app)
        XCTAssertTrue(app.staticTexts["Atlas alerts"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Settings"].exists)
        let last = app.buttons["notifications.continue"].exists
            ? app.buttons["notifications.continue"] : app.buttons["notifications.skip"]
        LocalEntry.reveal(last, in: app)
        last.tap()
        let intro = app.buttons["showcase.skip"]
        XCTAssertTrue(intro.waitForExistence(timeout: 8))
        intro.tap()
        assertHome(app)
        app.terminate()

        app.launch()
        assertHome(app)
        XCTAssertFalse(app.buttons["showcase.skip"].exists)
        capture("returning-home")
    }

    private func assertWelcome(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["Continue with Email"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Settings"].exists)
        XCTAssertFalse(app.buttons["health.connect"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["entry.apple.error"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["entry.expired"].exists)
    }

    private func assertHome(_ app: XCUIApplication) {
        LocalEntry.closeNews(app)
        let home = app.buttons["Settings"]
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        XCTAssertTrue(home.isHittable)
        XCTAssertFalse(app.buttons["Continue with Email"].exists)
        XCTAssertFalse(app.buttons["health.connect"].exists)
        XCTAssertFalse(app.staticTexts["Atlas alerts"].exists)
        XCTAssertFalse(app.buttons["launch.retry"].exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
