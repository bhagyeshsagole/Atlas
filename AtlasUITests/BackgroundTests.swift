import XCTest

/// Picking a background in Settings and during sign-up, with sample data.
@MainActor
final class BackgroundTests: XCTestCase {
    private func open(_ page: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments += ["--atlas-isolated-auth", "--atlas-persistent-auth"]
        app.launchEnvironment = ["ATLAS_STAGE": page, "ATLAS_SCENE": "multiSport"]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Scrolls until the whole tile is above `edge`, because a tile behind the buttons counts as hittable too.
    private func tile(_ name: String, _ app: XCUIApplication, above edge: CGFloat) -> XCUIElement {
        let tile = app.buttons["background.\(name)"]
        for _ in 0..<8 where !tile.exists || !tile.isHittable || tile.frame.maxY > edge { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(tile.isHittable && tile.frame.maxY <= edge, name)
        return tile
    }

    /// One tap applies. VoiceOver hears the name, light or dark, and which one is selected.
    func testOneTapApplies() {
        let app = open("background"), mist = app.buttons["background.mist"]
        XCTAssertTrue(mist.waitForExistence(timeout: 10))
        XCTAssertEqual(mist.label, "Mist, light")
        XCTAssertTrue(mist.isSelected)
        let obsidian = tile("obsidian", app, above: app.frame.maxY)
        XCTAssertEqual(obsidian.label, "Obsidian, dark")
        XCTAssertFalse(obsidian.isSelected)
        obsidian.tap()
        XCTAssertTrue(obsidian.wait(for: \.isSelected, toEqual: true, timeout: 3))
        shot("picked-obsidian")
    }

    /// Both buttons stay in view while the page scrolls through all the tiles.
    func testSignUpPageCanAlwaysBeLeft() {
        let app = open("backgroundprimer"), go = app.buttons["background.continue"], skip = app.buttons["background.skip"]
        XCTAssertTrue(go.waitForExistence(timeout: 10))
        XCTAssertTrue(go.isHittable && skip.isHittable)
        let rust = tile("rust", app, above: go.frame.minY)
        rust.tap()
        XCTAssertTrue(rust.wait(for: \.isSelected, toEqual: true, timeout: 3))
        XCTAssertTrue(go.isHittable && skip.isHittable)
        shot("sign-up-rust")
    }
}
