import SwiftUI
import UserNotifications

struct NotificationPrimer: View {
    let onContinue: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var consent: NotificationConsent?
    @State private var settingsFailed = false

    private var service: NotificationService { .shared }

    var body: some View {
        PermissionPage(picture: .reminders([service.morningHour, service.eveningHour], palette: Look.shared.palette), title: "Atlas alerts",
                       introduction: "In Atlas Settings, you can change reminder times and choose which alerts to receive.") {
            PermissionDetail("Morning check-in", icon: "sunrise", role: .sleep,
                             text: "Review your recovery at \(time(service.morningHour, service.morningMinute)) before you train.")
            PermissionDetail("Evening meals", icon: "fork.knife", role: .energy,
                             text: "Get a reminder at \(time(service.eveningHour, service.eveningMinute)) if you haven’t logged a meal that day.")
            PermissionDetail("After a workout", icon: "dumbbell", role: .training,
                             text: "When Atlas detects a Health workout without a matching log, it waits 30 seconds before asking you to add sets.")
        } note: {
            switch consent {
            case .settings:
                Text("Notifications are off for Atlas. You can turn them on in iOS Settings.")
            case .enabled:
                Text("Notifications are on for Atlas.")
            case .request, .none:
                Text("Atlas can also notify you about friend requests and activity.")
            }
        } actions: {
            switch consent {
            case .request:
                NotificationRequestButton { _ in onContinue() }
            case .settings:
                if settingsFailed {
                    AccessNotice(message: String(localized: "Open Settings on your device and select Notifications, then Atlas."), failed: true)
                }
                Button("Open iOS Settings") {
                    guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else {
                        settingsFailed = true
                        return
                    }
                    openURL(url) { opened in settingsFailed = !opened }
                }
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
                .accessibilityIdentifier("notifications.settings")
            case .enabled:
                Button("Continue to Atlas", action: onContinue)
                    .buttonStyle(AtlasActionStyle(emphasis: .primary))
                    .accessibilityIdentifier("notifications.continue")
            case .none:
                ProgressView("Checking notification access…")
            }

            if consent != .enabled {
                Button("Not now", action: onContinue)
                    .buttonStyle(AtlasActionStyle(emphasis: .secondary))
                    .accessibilityIdentifier("notifications.skip")
            }
        }
        .task(id: phase) {
            guard phase == .active || consent == nil else { return }
            let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            guard !Task.isCancelled else { return }
            consent = NotificationConsent(status)
        }
    }

    private func time(_ hour: Int, _ minute: Int) -> String {
        let components = DateComponents(hour: hour, minute: minute)
        return Calendar.current.date(from: components)?.formatted(date: .omitted, time: .shortened) ?? ""
    }
}
