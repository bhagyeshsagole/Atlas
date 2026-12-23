import XCTest

@MainActor
enum LocalRecovery {
    static func open(in app: XCUIApplication, cold: Bool = false) throws {
        guard ProcessInfo.processInfo.environment["ATLAS_LOOPBACK_QA"] == "1" else {
            throw XCTIssueError.unavailable
        }
        app.launchArguments.append("--atlas-isolated-auth")
        app.launch()
        let start = app.buttons["Continue with Email"]
        XCTAssertTrue(start.waitForExistence(timeout: 12))
        if !start.isHittable { app.swipeUp() }
        start.tap()
        let address = app.textFields["Email"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText("restore@atlas.invalid")
        let reset = app.buttons["Send reset link"]
        if !reset.isHittable { app.swipeUp() }
        reset.tap()
        let notice = app.descendants(matching: .any)["entry.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 6))
        XCTAssertTrue(notice.label.contains("reset link"), notice.label)
        if cold { app.terminate() }
        let url = try XCTUnwrap(URL(string: "atlas://auth-callback?code=atlas-local-reset"))
        app.open(url)
    }

    private enum XCTIssueError: Error { case unavailable }
}

@MainActor
final class RecoveryCallbackTests: XCTestCase {
    func testColdCallbackAndSessionIsolation() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        defer { app.terminate() }
        try LocalRecovery.open(in: app, cold: true)
        XCTAssertTrue(app.secureTextFields["New password"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.secureTextFields["Confirm password"].exists)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCTAssertFalse(system.alerts.firstMatch.waitForExistence(timeout: 2))
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(app.secureTextFields["New password"].isHittable)
        XCTAssertTrue(app.secureTextFields["Confirm password"].isHittable)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = "cold-recovery"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Continue with Email"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.secureTextFields["Confirm password"].exists)
    }
}
