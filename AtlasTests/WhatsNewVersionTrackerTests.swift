import Foundation
import Testing
@testable import Atlas

struct WhatsNewVersionTrackerTests {
    @Test func firstInstallSkipsWhatsNewAndRecordsCurrentVersion() {
        let defaults = makeDefaults("first")
        let tracker = WhatsNewVersionTracker(defaults: defaults, currentVersion: "1.0")

        #expect(!tracker.shouldShow())
        #expect(tracker.lastShownVersion == "1.0")
    }

    @Test func versionBumpShowsUntilMarked() {
        let defaults = makeDefaults("bump")
        defaults.set("1.0", forKey: "whatsNew.lastShownVersion")
        let tracker = WhatsNewVersionTracker(defaults: defaults, currentVersion: "1.1")

        #expect(tracker.shouldShow())
        tracker.markCurrentVersionShown()
        #expect(!tracker.shouldShow())
    }

    @Test func numericVersionComparisonHandlesDoubleDigits() {
        let defaults = makeDefaults("numeric")
        defaults.set("1.9", forKey: "whatsNew.lastShownVersion")

        #expect(WhatsNewVersionTracker(defaults: defaults, currentVersion: "1.10").shouldShow())
    }

    private func makeDefaults(_ suffix: String) -> UserDefaults {
        let suite = "WhatsNewVersionTrackerTests.\(suffix).\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }
}
