import XCTest

final class AccessibilityAuditTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments.append("--accessibility-audit")
        app.launch()
    }

    override func tearDownWithError() throws {
        app = nil
    }

    /// Baseline audit for the app's deterministic launch state. Additional
    /// authenticated screen-state audits should reuse this pattern as fixtures
    /// are added; an audit only evaluates elements currently on screen.
    @MainActor
    func testLaunchStateAccessibility() throws {
        try app.performAccessibilityAudit(for: .all)
    }
}
