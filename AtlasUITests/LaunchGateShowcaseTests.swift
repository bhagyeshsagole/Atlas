import XCTest

@MainActor
final class LaunchGateShowcaseTests: XCTestCase {
    func testIntroWaitsForSetupAndCanBeReplayed() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--atlas-persistent-auth"]
        defer {
            app.terminate()
            let cleanup = XCUIApplication()
            cleanup.launchArguments = ["--atlas-isolated-auth"]
            cleanup.launch()
            cleanup.terminate()
        }
        try LocalEntry.signIn(app)
        let skip = app.buttons["showcase.skip"]
        let done = app.buttons["showcase.continue"]
        XCTAssertFalse(skip.exists)
        let health = app.buttons["health.skip"]
        LocalEntry.reveal(health, in: app)
        health.tap()
        LocalEntry.passAbout(app)
        XCTAssertTrue(app.staticTexts["Atlas alerts"].waitForExistence(timeout: 6))
        XCTAssertFalse(skip.exists)
        let last = app.buttons["notifications.continue"].exists ? app.buttons["notifications.continue"] : app.buttons["notifications.skip"]
        LocalEntry.reveal(last, in: app)
        last.tap()
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["Settings"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        let pause = app.buttons["showcase.pause"]
        if pause.exists { pause.tap() }
        let card = app.descendants(matching: .any)["showcase.card"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 3))
        card.swipeLeft()
        wait(for: [expectation(for: NSPredicate(format: "value == %@", "Example 2 of 7"), evaluatedWith: card)], timeout: 4)
        card.swipeRight()
        wait(for: [expectation(for: NSPredicate(format: "value == %@", "Example 1 of 7"), evaluatedWith: card)], timeout: 4)
        if pause.exists { pause.tap() }
        done.tap()
        LocalEntry.closeNews(app)
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 8))
        settings.tap()
        let replay = app.buttons["showcase.replay"]
        LocalEntry.reveal(replay, in: app)
        replay.tap()
        XCTAssertTrue(skip.waitForExistence(timeout: 6))
        XCTAssertEqual(done.label, "Done")
        skip.tap()
        XCTAssertTrue(replay.waitForExistence(timeout: 4))
        app.terminate()
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        XCTAssertFalse(skip.exists)
    }

    func testLayoutWithLargerTypeAndRotation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { app.terminate(); device.orientation = original }
        for size in ["L", "XXXL", "AccessibilityXXXL"] {
            app.launchArguments = ["--atlas-isolated-auth", "--atlas-showcase-card", "3", "--atlas-showcase-time", "3.2",
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
            app.launch()
            for orientation in [UIDeviceOrientation.portrait, .landscapeLeft, .landscapeRight] {
                device.orientation = orientation
                for key in ["showcase.skip", "showcase.continue"] {
                    let button = app.buttons[key]
                    XCTAssertTrue(button.waitForExistence(timeout: 5))
                    XCTAssertTrue(button.isHittable)
                }
                let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
                shot.name = "showcase-type-\(size)-\(orientation.rawValue)"
                shot.lifetime = .keepAlways
                add(shot)
            }
            app.terminate()
        }
    }
}
