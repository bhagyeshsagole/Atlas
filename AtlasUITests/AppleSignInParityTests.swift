import XCTest

@MainActor
final class AppleSignInParityTests: XCTestCase {
    func testUnavailableOrCancelledAppleKeepsEmailAvailable() throws {
        let app = XCUIApplication()
        app.launch()
        let apple = app.buttons["entry.apple"]
        XCTAssertTrue(apple.waitForExistence(timeout: 10))
        XCTAssertTrue(apple.isEnabled)
        XCTAssertTrue(apple.label.contains("Apple"))
        capture("apple-ready")
        apple.tap()

        // The QA simulator has no Apple Account. Only dismiss system UI.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let failure = app.descendants(matching: .any)["entry.apple.error"]
        let cancel = [springboard.alerts.buttons["Close"], springboard.buttons["Cancel"], app.buttons["Cancel"]]
        var cancelled = false
        for _ in 0..<8 {
            if failure.exists { break }
            if let dismiss = cancel.first(where: { $0.exists && $0.isHittable }) {
                capture("apple-system")
                dismiss.tap()
                XCTAssertTrue(dismiss.waitForNonExistence(timeout: 4))
                cancelled = true
                break
            }
            if failure.waitForExistence(timeout: 0.5) { break }
        }
        let email = app.buttons["Continue with Email"]
        capture("apple-return")
        XCTAssertTrue(cancelled || failure.exists, "Expected a system cancel or an explicit sign-in error")
        XCTAssertTrue(apple.isEnabled)
        XCTAssertTrue(email.isHittable)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        email.tap()
        XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 4))
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
