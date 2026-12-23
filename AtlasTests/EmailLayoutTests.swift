import SwiftUI
import XCTest
@testable import Atlas

@MainActor
final class EmailLayoutTests: XCTestCase {
    func testNarrowForm() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let parent = UIViewController()
        window.rootViewController = parent
        window.isHidden = false
        defer { window.isHidden = true }
        for (name, style, type) in [
            ("light", UIUserInterfaceStyle.light, DynamicTypeSize.large),
            ("dark", .dark, .large),
            ("xxl", .light, .xxLarge),
            ("ax5", .dark, .accessibility5)
        ] {
            let controller = UIHostingController(rootView: EmailAccess()
                .environment(AuthViewModel())
                .dynamicTypeSize(type))
            controller.overrideUserInterfaceStyle = style
            let size = CGSize(width: 375, height: 740)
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
            await Task.yield()
            view.setNeedsLayout()
            view.layoutIfNeeded()
            let image = UIGraphicsImageRenderer(size: size).image { renderer in
                XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
            }
            let shot = XCTAttachment(image: image)
            shot.lifetime = .keepAlways
            shot.name = "form-" + name
            add(shot)
            XCTAssertEqual(image.size, size)
            let scroll = try XCTUnwrap(scrollIn(view))
            XCTAssertLessThanOrEqual(scroll.contentSize.width, size.width)
            XCTAssertGreaterThan(scroll.contentSize.height, 0)
            if type.isAccessibilitySize {
                XCTAssertGreaterThan(scroll.contentSize.height, size.height)
                scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - size.height), animated: false)
                view.layoutIfNeeded()
                let actions = UIGraphicsImageRenderer(size: size).image { _ in
                    XCTAssertTrue(view.drawHierarchy(in: view.bounds, afterScreenUpdates: true))
                }
                let bottom = XCTAttachment(image: actions)
                bottom.name = "form-ax5-actions"
                bottom.lifetime = .keepAlways
                add(bottom)
            } else {
                XCTAssertLessThanOrEqual(scroll.contentSize.height, size.height)
            }
        }
    }

    private func scrollIn(_ view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for child in view.subviews {
            if let scroll = scrollIn(child) { return scroll }
        }
        return nil
    }
}
