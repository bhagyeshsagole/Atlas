import SwiftUI
import UserNotifications

/// Which reminders arrive and when.
struct NotificationSettings: View {
    let account: UUID
    @State private var status: UNAuthorizationStatus?
    @State private var morning = NotificationService.shared.morningEnabled
    @State private var evening = NotificationService.shared.eveningEnabled
    @State private var afterWorkout = NotificationService.shared.postWorkoutEnabled
    @State private var workouts = SocialNotificationService.shared.friendWorkoutsEnabled
    @State private var meals = SocialNotificationService.shared.friendMealsEnabled
    @State private var requests = SocialNotificationService.shared.friendRequestsEnabled
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    private var service: NotificationService { .shared }

    var body: some View {
        AtlasForm {
            access
            if status != .denied {
                Section("Every day") {
                    SettingToggle("Morning check-in", detail: "Asks how you feel", isOn: $morning).onChange(of: morning) { service.morningEnabled = morning }
                    if morning { DatePicker("Time", selection: time(\.morningHour, \.morningMinute), displayedComponents: .hourAndMinute) }
                    SettingToggle("Food reminder", detail: "Only if you logged no meal that day", isOn: $evening).onChange(of: evening) { service.eveningEnabled = evening }
                    if evening { DatePicker("Time", selection: time(\.eveningHour, \.eveningMinute), displayedComponents: .hourAndMinute) }
                    SettingToggle("After a workout", detail: "30 seconds after a new workout ends", isOn: $afterWorkout).onChange(of: afterWorkout) { service.postWorkoutEnabled = afterWorkout }
                }
            }
            if let stores = AthleteSession.shared.stores, stores.account == account { ReminderTopics(stores: stores) }
            if status != .denied {
                Section("Friends") {
                    SettingToggle("Workouts", detail: "When a friend finishes one", isOn: $workouts).onChange(of: workouts) { SocialNotificationService.shared.friendWorkoutsEnabled = workouts }
                    SettingToggle("Meals", detail: "When a friend logs food", isOn: $meals).onChange(of: meals) { SocialNotificationService.shared.friendMealsEnabled = meals }
                    SettingToggle("Requests", detail: "New requests and accepted ones", isOn: $requests).onChange(of: requests) { SocialNotificationService.shared.friendRequestsEnabled = requests }
                }
            }
            SilentHoursEditor()
        }
        .navigationTitle("Notifications").navigationBarTitleDisplayMode(.inline)
        .task(id: phase) { if phase == .active { await refresh() } }
    }

    @ViewBuilder private var access: some View {
        if status == .notDetermined || status == .provisional {
            Section {
                NotificationRequestButton { new in
                    status = new
                    if new == .authorized { service.scheduleAllIfAuthorized() }
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
        }
        if status == .denied {
            Section {
                Text("Notifications are off for Atlas.").accessibilityIdentifier("notifications.off")
                Button("Open iOS Settings") { if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) } }
            } footer: { Text("Turn them on in iOS Settings to get reminders.") }
        }
    }

    private func refresh() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status == .authorized || status == .provisional { UIApplication.shared.registerForRemoteNotifications() }
    }

    private func time(_ hour: ReferenceWritableKeyPath<NotificationService, Int>, _ minute: ReferenceWritableKeyPath<NotificationService, Int>) -> Binding<Date> {
        Binding { Calendar.current.date(bySettingHour: service[keyPath: hour], minute: service[keyPath: minute], second: 0, of: .now) ?? .now } set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            service[keyPath: hour] = parts.hour ?? 0
            service[keyPath: minute] = parts.minute ?? 0
        }
    }
}

private struct SilentHoursEditor: View {
    @State private var hours = NotificationService.shared.quietHours
    @State private var isSame = false

    var body: some View {
        Section {
            Toggle("Silent hours", isOn: Binding(get: { hours != nil }, set: { apply($0 ? QuietHours(start: 22 * 60, end: 7 * 60) : nil) }))
            if let hours {
                DatePicker("Start", selection: time(\.start), displayedComponents: .hourAndMinute)
                DatePicker(hours.end < hours.start ? "End next day" : "End", selection: time(\.end), displayedComponents: .hourAndMinute)
                if isSame { Label("Choose different start and end times. Your previous times are still saved.", systemImage: "exclamationmark.triangle").font(.footnote) }
            }
        } footer: {
            if hours != nil { Text("Morning reminders wait until silent hours end. Atlas skips evening reminders during these hours. Other alerts from this device arrive without sound. Server alerts, including friend activity when Atlas is closed, stay the same.") }
        }
    }

    private func apply(_ value: QuietHours?) {
        if let value, value.start == value.end { isSame = true; return }
        (isSame, hours) = (false, value)
        NotificationService.shared.quietHours = value
        guard let stores = AthleteSession.shared.stores else { return }
        Task {
            await AlertScheduler(account: stores.account).schedule(stores.today, inSession: WorkoutSessionManager.shared.isSessionActive || ClimbingSessionManager.shared.isSessionActive, words: AthleteAlerts.words)
        }
    }

    private func time(_ key: WritableKeyPath<QuietHours, Int>) -> Binding<Date> {
        Binding {
            let minutes = hours?[keyPath: key] ?? 0
            return Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: .now) ?? .now
        } set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            guard var changed = hours, let hour = parts.hour, let minute = parts.minute else { return }
            changed[keyPath: key] = hour * 60 + minute
            apply(changed)
        }
    }
}
