#if DEBUG
import SwiftUI
import UIKit

extension Notification.Name {
    static let atlasDebugShake = Notification.Name("atlas.debug.shake")
}

private final class DebugShakeViewController: UIViewController {
    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        super.motionEnded(motion, with: event)
        guard motion == .motionShake else { return }
        NotificationCenter.default.post(name: .atlasDebugShake, object: nil)
    }
}

private struct DebugShakeDetector: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> DebugShakeViewController {
        let controller = DebugShakeViewController()
        controller.view.backgroundColor = .clear
        controller.view.isUserInteractionEnabled = false
        return controller
    }

    func updateUIViewController(_ uiViewController: DebugShakeViewController, context: Context) {
        if !uiViewController.isFirstResponder {
            uiViewController.becomeFirstResponder()
        }
    }
}

private struct DebugMenuTriggerModifier: ViewModifier {
    @State private var isPresented = false

    func body(content: Content) -> some View {
        content
            .background { DebugShakeDetector().frame(width: 0, height: 0) }
            .onReceive(NotificationCenter.default.publisher(for: .atlasDebugShake)) { _ in
                isPresented = true
            }
            .sheet(isPresented: $isPresented) {
                DebugMenuView()
                    .preferredColorScheme(.dark)
            }
    }
}

extension View {
    func atlasDebugMenuTrigger() -> some View {
        modifier(DebugMenuTriggerModifier())
    }
}
#endif
