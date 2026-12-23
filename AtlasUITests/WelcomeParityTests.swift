import XCTest

@MainActor
final class WelcomeParityTests: XCTestCase {
    func testWelcomeAndReturn() async throws {
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let initial = device.appearance
        defer { device.appearance = initial }
        for (name, style, textSize) in [
            ("light", XCUIDevice.Appearance.light, "L"),
            ("dark", .dark, "L"),
            ("xxl", .light, "XXL"),
            ("ax5", .dark, "AccessibilityXXXL")
        ] {
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + textSize]
            app.launch()
            defer { app.terminate() }
            let email = app.buttons["Continue with Email"]
            XCTAssertTrue(email.waitForExistence(timeout: 10))
            device.appearance = style
            XCTAssertTrue(app.staticTexts["Atlas"].exists)
            XCTAssertTrue(app.buttons["entry.apple"].exists)
            XCTAssertFalse(app.tabBars.firstMatch.exists)
            XCTAssertFalse(app.alerts.firstMatch.exists)
            // The simulator can ignore an appearance change during process launch.
            // Check the rendered canvas, not just the requested device preference.
            var shot = XCUIScreen.main.screenshot()
            for _ in 0..<10 where Self.darkCanvas(shot) != (style == .dark) {
                try await Task.sleep(for: .milliseconds(250))
                shot = XCUIScreen.main.screenshot()
            }
            XCTAssertEqual(Self.darkCanvas(shot), style == .dark, "Incorrect system appearance for " + name)
            capture("welcome-" + name, screenshot: shot)
            if !email.isHittable || email.frame.maxY > app.frame.maxY {
                app.swipeUp()
                capture("actions-" + name)
            }
            XCTAssertTrue(email.isHittable)
            XCTAssertLessThanOrEqual(email.frame.maxY, app.frame.maxY)
            XCTAssertTrue(app.buttons["entry.apple"].isHittable)
            let apple = app.buttons["entry.apple"]
            XCTAssertEqual(Self.darkCanvas(apple.screenshot(), inset: 0.12), style == .light,
                           "Apple button should contrast with the screen in " + name)
            email.tap()
            XCTAssertTrue(app.textFields["Email"].waitForExistence(timeout: 5))
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(email.waitForExistence(timeout: 4))
        }
    }

    private static func darkCanvas(_ shot: XCUIScreenshot, inset: CGFloat = 0) -> Bool? {
        guard let image = shot.image.cgImage,
              let patch = image.cropping(to: CGRect(x: 4 + Int(CGFloat(image.width) * inset), y: image.height / 2, width: 4, height: 4)),
              let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
                                      bytesPerRow: 1, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = context.data else { return nil }
        context.draw(patch, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return data.load(as: UInt8.self) < 128
    }

    private func capture(_ name: String, screenshot: XCUIScreenshot? = nil) {
        let shot = XCTAttachment(screenshot: screenshot ?? XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
