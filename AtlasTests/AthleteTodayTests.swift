#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteTodayTests: XCTestCase {
    func testRecoveryStates() async throws {
        let stores = await PreviewScene.multiSport.stores()
        defer { stores.close() }
        let sample = try XCTUnwrap(stores.recovery.score.value)
        for preview in ViewState.previews(sample) {
            try await render("athlete-state-" + preview.name, dark: true) {
                List {
                    AthleteState(state: preview.state, name: "recovery", retry: {}) { value in
                        RecoverySummary(value: value)
                    } empty: {
                        ConnectReadings(recovery: stores.recovery)
                    }
                }
            }
        }
    }

    func testDailyPages() async throws {
        let now = PreviewScene.noon
        let stores = await PreviewScene.multiSport.stores()
        defer { stores.close() }
        let original = stores.recovery.score.value
        XCTAssertNotNil(original)
        for dark in [true, false] {
            try await render("athlete-recovery", dark: dark) { RecoveryPage(stores: stores, now: now) }
            try await render("athlete-vital", dark: dark) {
                VitalPage(recovery: stores.recovery, vital: .hrvSDNN, editable: true)
            }
            try await render("athlete-load", dark: dark) { TrainingWeek(stores: stores, now: now) }
            try await render("athlete-sleep", dark: dark) { SleepPage(stores: stores, now: now) }
            try await render("athlete-line", dark: dark) { TimelinePage(stores: stores, now: now) }
            try await render("athlete-modes", dark: dark) { TrainingModes(recovery: stores.recovery) }
        }
        try await render("athlete-patterns", dark: true) { JournalPatterns(stores: stores) }
        XCTAssertEqual(stores.recovery.score.value, original)
        try await render("athlete-recovery-AX5", dark: true, size: .accessibility5) {
            RecoveryPage(stores: stores, now: now)
        }
        try await render("athlete-sleep-XXXL", dark: false, size: .xxxLarge) {
            SleepPage(stores: stores, now: now)
        }
        for scene in [PreviewScene.multiSport, .dayOne, .offlineGym, .missingSleep] {
            let day = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: now) ?? now
            let preview = await scene.stores(now: day)
            defer { preview.close() }
            try await render("athlete-home-\(scene.rawValue)", dark: true) {
                NavigationStack { TodayPage(stores: preview, isPreview: true) }
            }
            if scene == .missingSleep {
                try await render("athlete-night-gap", dark: true) { SleepPage(stores: preview, now: day) }
            }
        }
    }
}
#endif
