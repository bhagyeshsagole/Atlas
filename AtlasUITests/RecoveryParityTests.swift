import XCTest

@MainActor
final class RecoveryParityTests: XCTestCase {
    func testValidationFailureAndRetry() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.appearance
        defer {
            app.terminate()
            device.appearance = original
        }
        try LocalRecovery.open(in: app)
        let first = app.secureTextFields["New password"]
        let second = app.secureTextFields["Confirm password"]
        let save = app.buttons["recovery.save"]
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        device.appearance = .light
        XCTAssertTrue(second.isHittable)
        XCTAssertFalse(save.isEnabled)
        capture("recovery-light")
        first.tap()
        first.typeText("12345\n")
        second.typeText("12345")
        XCTAssertTrue(app.descendants(matching: .any)["recovery.short"].exists)
        XCTAssertFalse(save.isEnabled)
        capture("recovery-short")
        first.tap()
        let clear = String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5)
        first.typeText(clear + "123456\n")
        XCTAssertTrue(app.descendants(matching: .any)["recovery.mismatch"].exists)
        XCTAssertFalse(save.isEnabled)
        capture("recovery-mismatch")
        second.typeText(clear + "123456")
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertFalse(save.isEnabled)
        XCTAssertFalse(app.buttons["recovery.cancel"].isEnabled)
        capture("recovery-saving")
        let problem = app.descendants(matching: .any)["recovery.error"]
        XCTAssertTrue(problem.waitForExistence(timeout: 6))
        XCTAssertTrue(problem.label.contains("try again"), problem.label)
        XCTAssertTrue(save.isEnabled)
        device.appearance = .dark
        XCTAssertTrue(first.isEnabled)
        capture("recovery-retry")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 8))
        XCTAssertFalse(second.exists)
    }

    func testLargeTypeAndCancel() throws {
        continueAfterFailure = false
        let device = XCUIDevice.shared
        let original = device.appearance
        defer { device.appearance = original }
        for (name, size) in [("xxl", "XXL"), ("ax5", "AccessibilityXXXL")] {
            let app = XCUIApplication()
            defer { app.terminate() }
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
            try LocalRecovery.open(in: app)
            let first = app.secureTextFields["New password"]
            XCTAssertTrue(first.waitForExistence(timeout: 10))
            device.appearance = name == "xxl" ? .light : .dark
            XCTAssertTrue(app.buttons["recovery.cancel"].isHittable)
            capture("recovery-" + name)
            let save = app.buttons["recovery.save"]
            if !save.isHittable || save.frame.maxY > app.frame.maxY {
                app.swipeUp()
                capture("recovery-actions-" + name)
            }
            XCTAssertTrue(save.isHittable)
            app.buttons["recovery.cancel"].tap()
            XCTAssertTrue(first.waitForNonExistence(timeout: 4))
        }
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
