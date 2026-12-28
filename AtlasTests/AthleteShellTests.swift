#if DEBUG
import XCTest
import SwiftUI
@testable import Atlas

@MainActor
final class AthleteShellTests: XCTestCase {
    func testOnlyPlannedTopicsHaveWords() {
        for topic in AlertPlan.Topic.allCases {
            let words = AthleteAlerts.words(.init(id: "private-data", topic: topic, fireAt: .now))
            XCTAssertEqual(words != nil, [.morningBrief, .bedtime, .loadChange, .projectReset, .raceCountdown, .retest, .goalStep, .goalMark].contains(topic))
            XCTAssertFalse(words?.body.contains("private-data") == true)
        }
    }

    func testShellPreviews() async throws {
        let stores = await PreviewScene.multiSport.stores()
        let gym = await PreviewScene.offlineGym.stores()
        defer { stores.close(); gym.close() }
        XCTAssertTrue(stores.sharing.scope.canEdit)
        XCTAssertFalse(gym.sync.refused.isEmpty && gym.sync.waiting == 0)
        let before = stores.fuel.drinks
        for dark in [true, false] {
            try await render("shell-quick", dark: dark) {
                QuickLog(stores: stores) { _ in XCTFail("A preview must not navigate") }
            }
            try await render("shell-sports", dark: dark) { SportsSettings(today: stores.today) }
            try await render("shell-offline", dark: dark) { WaitingChanges(sync: gym.sync) }
            try await render("shell-journal", dark: dark) { DayJournal(stores: stores) }
            try await render("shell-alerts", dark: dark) { Form { ReminderTopics(stores: stores) } }
            try await render("shell-privacy", dark: dark) { Form { HealthAnalysisControl(account: stores.account) } }
            try await render("shell-weight", dark: dark) { IntakeForm(stores: stores, kind: nil) }
        }
        try await render("shell-sports-AX5", dark: true, size: .accessibility5) { SportsSettings(today: stores.today) }
        try await render("shell-quick-XXXL", dark: false, size: .xxxLarge) { QuickLog(stores: stores) { _ in } }
        XCTAssertEqual(stores.fuel.drinks, before)
    }
}

extension XCTestCase {
    @MainActor
    func render(_ name: String, dark: Bool, size: DynamicTypeSize = .large, @ViewBuilder body: () -> some View) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(rootView: NavigationStack { body() }.dynamicTypeSize(size))
        window.rootViewController = host
        window.overrideUserInterfaceStyle = dark ? .dark : .light
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(name.contains("vital") ? 800 : 340))
        XCTAssertEqual(host.view.bounds.size, window.bounds.size)
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            XCTAssertTrue(window.drawHierarchy(in: window.bounds, afterScreenUpdates: true))
        }
        let shot = XCTAttachment(image: image)
        shot.name = name + (dark ? "-dark" : "-light")
        shot.lifetime = .keepAlways
        add(shot)
    }
}
#endif
