import XCTest

/// App Store screenshot capture. Navigates the core tabs and saves each screen
/// as an `XCTAttachment` in the result bundle, ordered to match the storyboard
/// in `APP_STORE_METADATA.md` (alphabetical attachment names → App Store order).
///
/// Run on a signed-in device/simulator that has representative data:
///
///   xcodebuild test -scheme Atlas -project Atlas.xcodeproj \
///     -destination 'platform=iOS Simulator,name=iPhone 16 Pro Max' \
///     -only-testing AtlasUITests/ScreenshotUITests
///
/// The test is resilient: if a tab isn't present (e.g. run while signed out) it
/// captures whatever is on screen instead of failing, so it always produces a
/// reviewable set. A fully unattended pipeline (seeded data, no sign-in) would
/// need a dedicated screenshot/sample-data mode in the app target — see the T23
/// notes in `skillupdates.md`.
final class ScreenshotUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments.append("--screenshot-mode")
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    @MainActor
    func testCaptureStoreScreenshots() throws {
        capture("01-Today")
        navigate(toTab: "Goals", then: "02-Goals")
        navigate(toTab: "Progress", then: "03-Progress")
    }

    /// Taps a tab by its accessibility label (Today / Goals / Progress),
    /// then captures. No-ops the tap if the tab is absent.
    private func navigate(toTab label: String, then name: String) {
        let button = app.buttons[label]
        if button.waitForExistence(timeout: 5) {
            button.tap()
        }
        capture(name)
    }

    private func capture(_ name: String) {
        // Let the screen settle and any entrance animation finish.
        Thread.sleep(forTimeInterval: 1.2)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
