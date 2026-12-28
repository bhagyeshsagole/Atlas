import XCTest

@MainActor
final class NotificationPrimerParityTests: XCTestCase {
    private var system: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    private func dismissPasswordOffer(_ app: XCUIApplication) {
        // The password manager can present its own dialog after the sign-in transition.
        if app.buttons["Save"].exists && app.buttons["Not Now"].exists {
            app.buttons["Not Now"].tap()
        }
    }

    private func open(_ app: XCUIApplication, size: String = "L") throws {
        try LocalEntry.signIn(app, size: size)
        let skip = app.buttons["health.skip"]
        LocalEntry.reveal(skip, in: app)
        skip.tap()
        LocalEntry.passAbout(app)
        XCTAssertTrue(app.staticTexts["Atlas alerts"].waitForExistence(timeout: 5))
        dismissPasswordOffer(app)
        XCTAssertTrue(app.staticTexts["Morning check-in"].exists || app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Morning check-in")).firstMatch.exists)
        XCTAssertFalse(system.alerts.firstMatch.exists)
        XCTAssertFalse(app.buttons["UIA.Health.DoNotAllow.Button"].exists)
    }

    func testDeferAndOpenSettings() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        let app = XCUIApplication()
        defer { app.terminate() }
        device.appearance = .light
        try open(app)
        capture("notifications-light")
        device.appearance = .dark
        let allow = app.buttons["notifications.request"]
        let wasUndecided = allow.exists
        let denied = app.buttons["notifications.settings"].exists
        XCTAssertTrue(wasUndecided || denied || app.buttons["notifications.continue"].exists)
        capture("notifications-dark")
        app.buttons[wasUndecided || denied ? "notifications.skip" : "notifications.continue"].tap()
        verifyHome(app)
        app.buttons["Settings"].tap()
        let reminders = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Notifications")).firstMatch
        for _ in 0..<4 {
            if reminders.exists && reminders.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(reminders.waitForExistence(timeout: 5))
        XCTAssertTrue(reminders.isHittable)
        reminders.tap()
        if wasUndecided {
            XCTAssertTrue(allow.waitForExistence(timeout: 5))
            XCTAssertTrue(allow.isHittable)
            capture("notifications-settings")
        } else if denied {
            XCTAssertTrue(app.staticTexts["notifications.off"].waitForExistence(timeout: 5))
        } else {
            XCTAssertTrue(app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Morning check-in")).firstMatch.waitForExistence(timeout: 5))
        }
    }

    func testLargerType() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        for (name, size) in [("xxl", "XXL"), ("ax5", "AccessibilityXXXL")] {
            let app = XCUIApplication()
            defer { app.terminate() }
            device.appearance = name == "xxl" ? .light : .dark
            try open(app, size: size)
            capture("notifications-" + name)
            let last = app.buttons["notifications.continue"].exists
                ? app.buttons["notifications.continue"] : app.buttons["notifications.skip"]
            if name == "ax5" {
                app.swipeUp()
                capture("notifications-more-ax5")
            }
            LocalEntry.reveal(last, in: app)
            capture("notifications-actions-" + name)
        }
    }

    func testRequestOrPreviousDecision() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        try open(app)
        let allow = app.buttons["notifications.request"]
        if allow.exists {
            allow.tap()
            let dialog = system.alerts.firstMatch
            XCTAssertTrue(dialog.waitForExistence(timeout: 6))
            XCTAssertTrue(dialog.label.localizedCaseInsensitiveContains("notifications"), dialog.label)
            capture("notifications-request")
            dialog.buttons["Don’t Allow"].tap()
        } else if app.buttons["notifications.settings"].exists {
            XCTAssertTrue(app.buttons["notifications.settings"].isHittable)
            capture("notifications-denied")
            app.buttons["notifications.skip"].tap()
        } else {
            app.buttons["notifications.continue"].tap()
        }
        verifyHome(app)
    }

    private func verifyHome(_ app: XCUIApplication) {
        let intro = app.buttons["showcase.skip"]
        XCTAssertTrue(intro.waitForExistence(timeout: 8))
        intro.tap()
        XCTAssertFalse(system.alerts.firstMatch.waitForExistence(timeout: 3))
        dismissPasswordOffer(app)
        LocalEntry.closeNews(app)
        XCTAssertTrue(app.buttons["Settings"].waitForExistence(timeout: 8))
        dismissPasswordOffer(app)
        XCTAssertTrue(app.buttons["Settings"].isHittable)
        XCTAssertFalse(app.buttons["UIA.Health.DoNotAllow.Button"].exists)
        XCTAssertFalse(app.buttons["notifications.skip"].exists)
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
