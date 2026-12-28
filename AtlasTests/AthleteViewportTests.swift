#if DEBUG
import SwiftUI
import XCTest
@testable import Atlas

@MainActor
final class AthleteViewportTests: XCTestCase {
    func testAdaptationAtConstrainedSizes() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.overrideUserInterfaceStyle = .light
        window.isHidden = false
        let training = await PreviewScene.multiSport.stores()
        let food = await PreviewScene.food.stores()
        let friend = await PreviewScene.friendScope.stores()
        let now = PreviewScene.noon
        defer { window.isHidden = true; training.close(); food.close(); friend.close() }
        training.highlights.set(.wrapped, on: true)
        let month = try XCTUnwrap(Calendar.current.dateInterval(of: .month, for: now))
        let recap = try XCTUnwrap(training.highlights.wrapped(month).value)
        let counts = training.history.current.sets.count
        let drinks = food.fuel.drinks
        for (variant, size, type) in [
            ("narrow", CGSize(width: 375, height: 667), UIContentSizeCategory.extraExtraExtraLarge),
            ("AX5", CGSize(width: 402, height: 874), .accessibilityExtraExtraExtraLarge),
            ("landscape", CGSize(width: 874, height: 402), .extraExtraExtraLarge),
            ("tablet", CGSize(width: 744, height: 1024), .large)
        ] {
            func capture(_ name: String, @ViewBuilder content: () -> some View) async throws {
                let host = UIHostingController(rootView: NavigationStack { content() })
                host.traitOverrides.accessibilityContrast = .high
                host.traitOverrides.preferredContentSizeCategory = type
                host.traitOverrides.horizontalSizeClass = variant == "tablet" ? .regular : .compact
                host.traitOverrides.verticalSizeClass = variant == "landscape" ? .compact : .regular
                parent.addChild(host)
                parent.view.addSubview(host.view)
                host.view.frame = CGRect(origin: .zero, size: size)
                host.didMove(toParent: parent)
                defer {
                    host.willMove(toParent: nil)
                    host.view.removeFromSuperview()
                    host.removeFromParent()
                }
                try await Task.sleep(for: .milliseconds(420))
                host.view.layoutIfNeeded()
                XCTAssertEqual(host.traitCollection.accessibilityContrast, .high)
                XCTAssertEqual(host.traitCollection.preferredContentSizeCategory, type)
                XCTAssertEqual(host.traitCollection.userInterfaceStyle, .light)
                let shot = UIGraphicsImageRenderer(size: size).image { _ in
                    XCTAssertTrue(host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true))
                }
                let attachment = XCTAttachment(image: shot)
                attachment.name = "athlete-size-\(variant)-\(name)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            try await capture("today") { TodayPage(stores: training, isPreview: true) }
            try await capture("load") { TrainingWeek(stores: training, now: now) }
            try await capture("strength") { StrengthPage(stores: training) }
            try await capture("hang") { HangPage(stores: training) }
            try await capture("nutrition") { FoodInsights(stores: food, now: now) }
            try await capture("friend") { FriendSummaryPage(stores: friend, person: PreviewScene.friend) }
            try await capture("review") { ReviewDeck(summary: recap, compare: true) }
            try await capture("season") { SeasonPage(stores: training) }
            try await capture("shoes") { ShoePage(stores: training) }
        }
        XCTAssertEqual(training.history.current.sets.count, counts)
        XCTAssertEqual(food.fuel.drinks, drinks)
        XCTAssertNil(training.climbing.clock)
    }
}
#endif
