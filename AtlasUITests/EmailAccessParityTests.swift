import XCTest

@MainActor
final class EmailAccessParityTests: XCTestCase {
    func testEmailValidationRetryResetAndPendingRegistration() throws {
        guard ProcessInfo.processInfo.environment["ATLAS_LOOPBACK_QA"] == "1" else {
            return XCTFail("Run tools/astra/verify test AtlasUITests/EmailAccessParityTests on the isolated simulator.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launch()
        let start = app.buttons["Continue with Email"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()
        let address = app.textFields["Email"]
        let secret = app.secureTextFields["Password"]
        let submit = app.buttons["Sign In"]
        let reset = app.buttons["Send reset link"]
        let notice = app.descendants(matching: .any)["entry.notice"]
        XCTAssertTrue(address.waitForExistence(timeout: 4))
        XCTAssertFalse(submit.isEnabled)
        XCTAssertFalse(reset.isEnabled)
        address.tap()
        address.typeText("set@atlas.invalid\n")
        secret.typeText("12345")
        XCTAssertFalse(submit.isEnabled)
        XCTAssertTrue(app.staticTexts["Use at least 6 characters."].exists)
        capture("email-short")
        secret.typeText("6")
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        let working = app.buttons["Signing in…"]
        XCTAssertTrue(working.waitForExistence(timeout: 2))
        XCTAssertFalse(working.isEnabled)
        XCTAssertFalse(reset.isEnabled)
        capture("email-loading")

        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        XCTAssertTrue(notice.label.contains("email or password is incorrect"))
        XCTAssertEqual(address.value as? String, "set@atlas.invalid")
        XCTAssertTrue(submit.isEnabled)
        capture("email-retry")

        reset.tap()
        expectNotice(notice, contains: "check your email for a reset link")
        capture("email-reset")
        app.buttons["Create Account"].tap()
        XCTAssertFalse(notice.exists)
        let back = app.buttons["Have an account? Sign In"]
        back.tap()
        XCTAssertTrue(submit.isEnabled)
        app.buttons["Create Account"].tap()
        XCTAssertTrue(back.exists)
        let create = app.buttons["Create Account"]
        XCTAssertTrue(create.isEnabled)
        create.tap()
        expectNotice(notice, contains: "confirm your account")
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(submit.isEnabled)
        XCTAssertTrue(address.isEnabled)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        capture("email-confirm")
    }

    func testTransportLossKeepsDraftAndAllowsRetry() throws {
        guard ProcessInfo.processInfo.environment["ATLAS_LOOPBACK_QA"] == "1" else {
            return XCTFail("Run tools/astra/verify test AtlasUITests/EmailAccessParityTests on the isolated simulator.")
        }
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXL"]
        let device = XCUIDevice.shared
        let initial = device.appearance
        defer { device.appearance = initial }
        app.launch()
        let start = app.buttons["Continue with Email"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        device.appearance = .dark
        start.tap()
        let address = app.textFields["Email"]
        XCTAssertTrue(address.waitForExistence(timeout: 4))
        address.tap()
        address.typeText("offline@atlas.invalid\n")
        app.secureTextFields["Password"].typeText("123456\n")
        let notice = app.descendants(matching: .any)["entry.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 12))
        capture("email-transport")
        XCTAssertTrue(notice.label.contains("connect"), notice.label)
        XCTAssertTrue(address.isEnabled)
        XCTAssertEqual(address.value as? String, "offline@atlas.invalid")
        XCTAssertTrue(app.buttons["Sign In"].isEnabled)
        XCTAssertTrue(app.buttons["Send reset link"].isEnabled)
        address.tap()
        address.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertFalse(notice.exists)
    }

    private func expectNotice(_ notice: XCUIElement, contains phrase: String) {
        let result = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label CONTAINS[c] %@", phrase),
            object: notice
        )
        XCTAssertEqual(XCTWaiter.wait(for: [result], timeout: 5), .completed)
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
