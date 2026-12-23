import XCTest

@MainActor
final class EntryBaselineTests: XCTestCase {
    func testEntry() throws {
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let initial = device.appearance
        defer { device.appearance = initial }
        for style in [XCUIDevice.Appearance.light, .dark] {
            let name = style == .light ? "light" : "dark"
            device.appearance = style
            app.launch()
            let email = app.buttons["Continue with Email"]
            XCTAssertTrue(email.waitForExistence(timeout: 15))
            capture("welcome-" + name)
            email.tap()
            XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 4))
            capture("sign-in-" + name)
            app.buttons["Create Account"].tap()
            XCTAssertTrue(app.buttons["Have an account? Sign In"].waitForExistence(timeout: 4))
            capture("create-" + name)
            app.terminate()
        }
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        image.lifetime = .keepAlways
        image.name = name
        add(image)
    }
}
