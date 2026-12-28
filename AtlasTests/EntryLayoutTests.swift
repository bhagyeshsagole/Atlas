import Auth
import SwiftUI
import XCTest
@testable import Atlas

@MainActor
final class EntryLayoutTests: XCTestCase {
    /// Observe the actual SwiftUI subtree, including a direct change of account.
    /// None of the synthetic identities are written to the SDK or Keychain.
    func testLaunchGateReplacesPrivateContentAtAccountBoundaries() async throws {
        let auth = AuthViewModel()
        for _ in 0..<100 where auth.entry == .restoring {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(auth.entry, .welcome)
        let a = User(id: UUID(), appMetadata: [:], userMetadata: [:], aud: "authenticated",
                     createdAt: Date(), updatedAt: Date())
        let b = User(id: UUID(), appMetadata: [:], userMetadata: [:], aud: "authenticated",
                     createdAt: Date(), updatedAt: Date())
        let router = AppDeepLinkRouter()
        var destinations: [AppDeepLinkRouter.Action] = []
        var presentations = [EntryPolicy]()
        var dismissals = 0
        let name = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let intro = IntroHistory(defaults: defaults)
        intro.finish(a.id)
        intro.finish(b.id)
        let gate = LaunchGate(history: intro) {
            Text("Account content")
                .onAppear {
                    presentations.append(auth.entry)
                    if let pending = router.pendingAction {
                        destinations.append(pending)
                        router.pendingAction = nil
                    }
                }
                .onDisappear { dismissals += 1 }
        }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: gate.environment(auth))
        window.isHidden = false
        defer { window.isHidden = true }

        func settle() async throws {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
        }

        try await settle()
        auth.authState = .loading
        try await settle()
        auth.authState = .authenticated(a)
        try await settle()
        XCTAssertTrue(presentations.isEmpty)
        auth.onboardingComplete = true
        try await settle()
        XCTAssertEqual(presentations, [.signedIn(a.id)])
        auth.authState = .authenticated(b)
        try await settle()
        XCTAssertEqual(presentations, [.signedIn(a.id), .signedIn(b.id)])
        XCTAssertEqual(dismissals, 1)
        auth.authState = .loading
        try await settle()
        XCTAssertEqual(dismissals, 2)
        auth.authState = .unauthenticated
        try await settle()
        XCTAssertEqual(presentations.count, 2)

        IntroHistory.erase(b.id, defaults: defaults)
        XCTAssertTrue(router.route(Route.Feature.journal.url))
        auth.onboardingComplete = true
        auth.authState = .authenticated(b)
        try await settle()
        XCTAssertEqual(presentations.count, 2, "A new sign-in must wait before building Home.")
        XCTAssertTrue(intro.needsIntro(.signedIn(b.id)))
        XCTAssertEqual(router.pendingAction, .openTab(0))
        XCTAssertTrue(destinations.isEmpty)
        intro.finish(b.id)
        try await settle()
        XCTAssertEqual(presentations.count, 3)
        XCTAssertEqual(destinations, [.openTab(0)])
        XCTAssertNil(router.pendingAction)
    }

    func testLaunchStates() async throws {
        for (stage, name) in [(LaunchStatus.Stage.checking, "checking"),
                              (.delayed, "delayed"), (.unreachable, "unreachable")] {
            try await check(name, launch: true) {
                LaunchStatus(stage: stage, retry: { XCTFail("Unexpected retry") },
                             signOut: { XCTFail("Unexpected sign-out") })
            }
        }
        let auth = AuthViewModel()
        try await check("expired", launch: true) {
            Welcome(sessionExpired: true).environment(auth)
        }
    }

    func testNotifications() async throws {
        XCTAssertEqual(NotificationConsent(.authorized), .enabled)
        XCTAssertEqual(NotificationConsent(.ephemeral), .enabled)
        XCTAssertEqual(NotificationConsent(.notDetermined), .request)
        XCTAssertEqual(NotificationConsent(.provisional), .request)
        XCTAssertEqual(NotificationConsent(.denied), .settings)
        try await check("notifications") {
            NotificationPrimer { XCTFail("Advanced without a choice") }
        }
    }

    func testHealth() async throws {
        XCTAssertEqual(PermissionFlow.firstStep(healthAvailable: false), .about)
        XCTAssertEqual(PermissionFlow.firstStep(healthAvailable: true), .health)
        try await check("health") { HealthPrimer(onContinue: { XCTFail("Advanced without a choice") }) }
    }

    func testAboutYou() async throws {
        let stores = await PreviewScene.dayOne.stores()
        defer { stores.close() }
        XCTAssertTrue(AboutPrimer.isNeeded(stores))
        try await check("about") { AboutPrimer(stores: stores) { XCTFail("Advanced without a choice") } }
        stores.preferences.change { $0.sex = .other }
        XCTAssertFalse(AboutPrimer.isNeeded(stores))
    }

    /// The background page comes once, and not to someone who picked one on another phone.
    func testBackground() async throws {
        let stores = await PreviewScene.dayOne.stores()
        defer { stores.close() }
        XCTAssertFalse(BackgroundPrimer.isNeeded(nil))
        XCTAssertTrue(BackgroundPrimer.isNeeded(stores))
        try await check("background") { BackgroundPrimer(stores: stores) { XCTFail("Advanced without a choice") } }
        XCTAssertNil(stores.preferences.background, "Looking at the page picks nothing")
        stores.preferences.change { $0.background = .sakura }
        XCTAssertFalse(BackgroundPrimer.isNeeded(stores))
    }

    func testRecovery() async throws {
        try await check("recovery") { Recovery(auth: AuthViewModel()) }
    }

    /// Exercise the actual SwiftUI content at constrained and regular widths.
    /// Device tests cover the system sheet, keyboard, scrolling and dismissal.
    private func check<Content: View>(_ name: String, launch: Bool = false, @ViewBuilder makeView: () -> Content) async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }

        var variants = [
            ("narrow", CGSize(width: 375, height: 667), UIUserInterfaceStyle.light, DynamicTypeSize.xxLarge),
            ("wide", CGSize(width: 744, height: 1024), .dark, .large)
        ]
        if launch {
            let phone = CGSize(width: 402, height: 874)
            variants += [("light", phone, .light, .large), ("dark", phone, .dark, .large),
                         ("ax5", phone, .dark, .accessibility5)]
        }
        for (variant, size, style, type) in variants {
            let highContrast = variant == "narrow" || variant == "wide"
            let controller = UIHostingController(rootView: makeView()
                .dynamicTypeSize(type)
                .environment(\.horizontalSizeClass, size.width > 600 ? .regular : .compact))
            controller.traitOverrides.accessibilityContrast = highContrast ? .high : .normal
            controller.overrideUserInterfaceStyle = style
            parent.addChild(controller)
            let view = try XCTUnwrap(controller.view)
            parent.view.addSubview(view)
            view.frame = CGRect(origin: .zero, size: size)
            controller.didMove(toParent: parent)
            defer {
                controller.willMove(toParent: nil)
                view.removeFromSuperview()
                controller.removeFromParent()
            }
            try await Task.sleep(for: .milliseconds(500))
            view.setNeedsLayout()
            view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: size).image { _ in
                XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
            }
            let shot = XCTAttachment(image: image)
            shot.lifetime = .keepAlways
            shot.name = "\(name)-\(variant)" + (highContrast ? "-contrast" : "")
            add(shot)
            XCTAssertEqual(view.traitCollection.accessibilityContrast, highContrast ? .high : .normal)
            let scroll = try XCTUnwrap(contentScroll(in: view))
            XCTAssertGreaterThan(scroll.contentSize.height, 0)
            XCTAssertLessThanOrEqual(scroll.contentSize.width, size.width)
            let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
            if launch, bottom > scroll.contentOffset.y + 1 {
                scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                try await Task.sleep(for: .milliseconds(250))
                let actions = UIGraphicsImageRenderer(size: size).image { _ in
                    XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
                }
                let end = XCTAttachment(image: actions)
                end.lifetime = .keepAlways
                end.name = "\(name)-\(variant)-actions"
                add(end)
            }
        }
    }

    private func contentScroll(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView, scroll.bounds.width >= 300 { return scroll }
        for child in view.subviews {
            if let scroll = contentScroll(in: child) { return scroll }
        }
        return nil
    }
}
