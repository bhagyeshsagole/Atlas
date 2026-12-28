import XCTest

/// How long the app takes until its first frame. Run it on a phone for a number that counts.
final class StartSpeedTests: XCTestCase {
    func testColdStart() {
        let options = XCTMeasureOptions()
        options.iterationCount = 5
        measure(metrics: [XCTApplicationLaunchMetric()], options: options) { XCUIApplication().launch() }
    }
}
