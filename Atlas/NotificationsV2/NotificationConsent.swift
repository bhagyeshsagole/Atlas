import SwiftUI
import UserNotifications

/// iOS owns the decision. A saved flag can outlive an interrupted dialog.
enum NotificationConsent: Equatable {
    case request, settings, enabled

    init(_ status: UNAuthorizationStatus) {
        switch status {
        case .notDetermined, .provisional: self = .request
        case .denied: self = .settings
        case .authorized, .ephemeral: self = .enabled
        @unknown default: self = .settings
        }
    }

    @MainActor
    static func requestFromTap() async throws -> UNAuthorizationStatus {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard NotificationConsent(status) == .request else { return status }
        try Task.checkCancellation()
        _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
        let decision = await center.notificationSettings().authorizationStatus
        if decision != .notDetermined {
            UserDefaults.standard.set(true, forKey: "notif.permissionAsked")
        }
        return decision
    }
}

struct NotificationRequestButton: View {
    let onDecision: (UNAuthorizationStatus) -> Void
    @State private var requesting = false
    @State private var failed = false
    @AccessibilityFocusState private var speakFailure: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            if failed {
                AccessNotice(message: String(localized: "Atlas couldn’t check notification access. Try again."), failed: true)
                    .accessibilityFocused($speakFailure)
            }
            Button {
                failed = false
                requesting = true
            } label: {
                Text(requesting ? "Waiting for iOS…" : "Allow notifications")
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: requesting))
            .disabled(requesting)
            .accessibilityIdentifier("notifications.request")
        }
        .task(id: requesting) {
            guard requesting else { return }
            let status = try? await NotificationConsent.requestFromTap()
            guard !Task.isCancelled else { return }
            requesting = false
            if let status, status != .notDetermined {
                onDecision(status)
            } else {
                failed = true
                speakFailure = true
            }
        }
    }
}
