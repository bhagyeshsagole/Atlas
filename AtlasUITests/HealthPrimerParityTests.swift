import XCTest

@MainActor
enum LocalEntry {
    private enum FixtureError: Error { case unavailable }

    static func signIn(_ app: XCUIApplication, size: String = "L") throws {
        guard ProcessInfo.processInfo.environment["ATLAS_LOOPBACK_QA"] == "1" else {
            throw FixtureError.unavailable
        }
        app.launchArguments += ["--atlas-isolated-auth", "--atlas-intro-suite", UUID().uuidString, "-UIPreferredContentSizeCategoryName",
                                "UICTContentSizeCategory" + size]
        app.launch()
        let start = app.buttons["Continue with Email"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        if !start.isHittable { app.swipeUp() }
        start.tap()
        let email = app.textFields["Email"]
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        email.tap()
        email.typeText("entry@atlas.invalid\n")
        app.secureTextFields["Password"].typeText("654321\n")
        XCTAssertTrue(app.buttons["health.connect"].waitForExistence(timeout: 8))
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let offer = app.buttons["Not Now"]
        if offer.waitForExistence(timeout: 6) || system.buttons["Not Now"].exists {
            let dismiss = offer.exists ? offer : system.buttons["Not Now"]
            // Passwords can publish its buttons before the presentation finishes.
            XCTAssertTrue(dismiss.wait(for: \.isHittable, toEqual: true, timeout: 4))
            dismiss.tap()
            if !dismiss.waitForNonExistence(timeout: 2), dismiss.isHittable {
                dismiss.tap()
            }
            XCTAssertTrue(dismiss.waitForNonExistence(timeout: 4))
        }
    }

    /// The page that asks for sex, year of birth, height and weight. Without an answer it lets people go on.
    static func passAbout(_ app: XCUIApplication, picking sex: String? = nil) {
        XCTAssertTrue(app.staticTexts["About you"].firstMatch.waitForExistence(timeout: 6))
        let go = app.buttons["about.continue"], skip = app.buttons["about.skip"]
        XCTAssertTrue(go.waitForExistence(timeout: 2))
        XCTAssertFalse(go.isEnabled)
        if let sex {
            app.buttons["about.sex"].firstMatch.tap()
            app.buttons[sex].firstMatch.tap()
            XCTAssertTrue(go.wait(for: \.isEnabled, toEqual: true, timeout: 4))
            go.tap()
        } else {
            reveal(skip, in: app)
            skip.tap()
        }
        passBackground(app)
    }

    /// The page with the backgrounds follows. Its buttons stay in view at every text size.
    static func passBackground(_ app: XCUIApplication) {
        let skip = app.buttons["background.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["background.continue"].isHittable && skip.isHittable)
        skip.tap()
    }

    /// A phone that had an earlier version sees what changed, once.
    static func closeNews(_ app: XCUIApplication, waiting seconds: TimeInterval = 2) {
        let title = app.staticTexts["What’s New"].firstMatch
        guard title.waitForExistence(timeout: seconds) else { return }
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(title.waitForNonExistence(timeout: 4))
    }

    static func reveal(_ button: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if button.isHittable && button.frame.maxY <= app.frame.maxY { break }
            app.swipeUp()
        }
        XCTAssertTrue(button.isHittable)
    }
}

@MainActor
final class HealthPrimerParityTests: XCTestCase {
    func testSkipWithoutPrompt() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        for (name, size) in [("light", "L"), ("xxl", "XXL"), ("ax5", "AccessibilityXXXL")] {
            let app = XCUIApplication()
            defer { app.terminate() }
            device.appearance = name == "ax5" ? .dark : .light
            try LocalEntry.signIn(app, size: size)
            let skip = app.buttons["health.skip"]
            XCTAssertTrue(skip.waitForExistence(timeout: 8))
            XCTAssertTrue(app.buttons["health.connect"].isEnabled)
            XCTAssertTrue(app.staticTexts["Apple Health"].exists)
            XCTAssertFalse(app.buttons["UIA.Health.DoNotAllow.Button"].exists)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            capture("health-" + name)
            if name != "light" {
                app.swipeUp()
                capture("health-more-" + name)
            }
            LocalEntry.reveal(skip, in: app)
            if name == "ax5" { capture("health-actions-ax5") }
            skip.tap()
            XCTAssertTrue(app.staticTexts["About you"].firstMatch.waitForExistence(timeout: 6))
            capture("about-" + name)
            LocalEntry.passAbout(app, picking: name == "light" ? "Female" : nil)
            XCTAssertTrue(app.staticTexts["Atlas alerts"].waitForExistence(timeout: 4))
            XCTAssertFalse(skip.exists)
            XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        }
    }

    func testConnectWithoutSharing() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.appearance
        defer {
            app.terminate()
            device.appearance = original
        }
        device.appearance = .dark
        try LocalEntry.signIn(app)
        let connect = app.buttons["health.connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 8))
        XCTAssertTrue(connect.wait(for: \.isHittable, toEqual: true, timeout: 4))
        capture("health-dark")
        connect.tap()
        let decline = app.buttons["UIA.Health.DoNotAllow.Button"]
        if decline.waitForExistence(timeout: 3) {
            capture("health-request")
            for _ in 0..<6 where !decline.isHittable { app.swipeUp() }
            XCTAssertTrue(decline.isHittable)
            capture("health-request-options")
            decline.tap()
            let confirmation = app.alerts["Health Access"].buttons["OK"]
            if confirmation.waitForExistence(timeout: 3) { confirmation.tap() }
        }
        // iOS may already have the athlete’s answer from a previous run.
        LocalEntry.passAbout(app)
        XCTAssertTrue(app.staticTexts["Atlas alerts"].waitForExistence(timeout: 6))
        XCTAssertFalse(connect.exists)
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
