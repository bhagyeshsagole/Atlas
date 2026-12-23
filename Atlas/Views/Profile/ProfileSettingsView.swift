import SwiftUI
import Auth
import HealthKit
import UserNotifications
import AppIntents

private enum SettingsSaveSection: String, CaseIterable {
    case profile
    case goals
}

private extension Notification.Name {
    static let settingsSaveRequested = Notification.Name("settingsSaveRequested")
    static let settingsSaveCompleted = Notification.Name("settingsSaveCompleted")
    static let settingsSaveFailed = Notification.Name("settingsSaveFailed")
}

// MARK: - ProfileSettingsView

struct ProfileSettingsView: View {

    let userId: UUID

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var profileService = ProfileService.shared

    @State private var isSavingAll = false
    @State private var pendingSaveSections: Set<SettingsSaveSection> = []
    @State private var settingsSaveError: String?

    // Notification toggles — backed by UserDefaults inside NotificationService
    private var notifService: NotificationService { NotificationService.shared }
    @State private var morningOn:     Bool = NotificationService.shared.morningEnabled
    @State private var eveningOn:     Bool = NotificationService.shared.eveningEnabled
    @State private var postWorkoutOn: Bool = NotificationService.shared.postWorkoutEnabled

    // Social notification toggles — backed by UserDefaults inside SocialNotificationService
    private var socialNotifService: SocialNotificationService { SocialNotificationService.shared }
    @State private var friendWorkoutsOn:  Bool = SocialNotificationService.shared.friendWorkoutsEnabled
    @State private var friendMealsOn:     Bool = SocialNotificationService.shared.friendMealsEnabled
    @State private var friendRequestsOn:  Bool = SocialNotificationService.shared.friendRequestsEnabled
    @Environment(\.scenePhase) private var scenePhase
    @State private var notifAuthStatus: UNAuthorizationStatus?
    @State private var morningTime: Date = {
        let svc = NotificationService.shared
        return Calendar.current.date(bySettingHour: svc.morningHour, minute: svc.morningMinute, second: 0, of: Date()) ?? Date()
    }()
    @State private var eveningTime: Date = {
        let svc = NotificationService.shared
        return Calendar.current.date(bySettingHour: svc.eveningHour, minute: svc.eveningMinute, second: 0, of: Date()) ?? Date()
    }()
    // Expand state for time pickers
    @State private var morningPickerExpanded = false
    @State private var eveningPickerExpanded = false

    // Delete account
    @State private var showDeleteAccountConfirm = false
    @State private var showExportSheet = false

    // Mutual sharing privacy. New/legacy accounts stay private until these
    // preferences are explicitly saved at least once.
    @State private var shareWorkoutsOn: Bool = false
    @State private var shareMealsOn:    Bool = false
    @State private var shareSleepOn:    Bool = false

    var body: some View {
        NavigationStack {
            List {
                Section("YOU") {
                    settingsLink(title: "Profile & Goals", subtitle: "Name, units and nutrition", icon: "person.crop.circle.fill", color: Theme.accent) {
                        settingsPage(title: "Profile & Goals") {
                            ProfileFormSection(userId: userId)
                            NutritionGoalsSection(userId: userId)
                        }
                    }
                    settingsLink(title: "Home Tracking", subtitle: "Workout types and weekly targets", icon: "house.fill", color: Theme.accentLifting) {
                        settingsPage(title: "Home Tracking") { HomeTrackingSection() }
                    }
                    settingsLink(title: "Coach", subtitle: "Connection and access", icon: "person.2.fill", color: Theme.accentRunning) {
                        settingsPage(title: "Coach") { CoachConnectionSection(userId: userId) }
                    }
                }

                Section("APP") {
                    settingsLink(title: "Apple Health", subtitle: "Connection and permissions", icon: "heart.fill", color: .pink) {
                        settingsPage(title: "Apple Health") { healthSection }
                    }
                    settingsLink(title: "Notifications", subtitle: "Reminders and friend activity", icon: "bell.badge.fill", color: .orange) {
                        settingsPage(title: "Notifications") { notificationsSection }
                            .task(id: scenePhase) {
                                if scenePhase == .active { await refreshNotificationStatus() }
                            }
                    }
                    settingsLink(title: "Privacy & Sharing", subtitle: "Choose what friends can see", icon: "hand.raised.fill", color: .blue) {
                        settingsPage(title: "Privacy & Sharing") { sharingSection }
                            .task { await loadSharingPreferences() }
                    }
                    settingsLink(title: "Export My Data", subtitle: "Download a copy of your Atlas data", icon: "square.and.arrow.down.on.square.fill", color: .teal) {
                        DataExportView(userId: userId)
                    }
                    settingsLink(title: "Siri & Shortcuts", subtitle: "Voice commands and quick actions", icon: "waveform", color: .purple) {
                        settingsPage(title: "Siri & Shortcuts") { siriShortcutsSection }
                    }
                }

                Section("ABOUT") {
                    settingsLink(title: "Send Feedback", subtitle: "Report a bug or suggest an improvement", icon: "bubble.left.and.text.bubble.right.fill", color: Theme.accent) {
                        FeedbackFormView(userId: userId)
                    }
                    settingsExternalLink(title: "Privacy Policy", subtitle: "How Atlas handles your data", icon: "hand.raised.fill", color: .blue, urlString: Config.privacyPolicyURL)
                    settingsExternalLink(title: "Terms of Service", subtitle: "The terms for using Atlas", icon: "doc.text.fill", color: Theme.textSecondary, urlString: Config.termsOfServiceURL)
                    settingsLink(title: "About Atlas", subtitle: "Version and creator", icon: "info.circle.fill", color: Theme.textSecondary) {
                        settingsPage(title: "About Atlas") {
                            aboutSection
                            creatorSection
                        }
                    }
                }

                Section {
                    signOutSection
                    deleteAccountSection
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Delete your account?", isPresented: $showDeleteAccountConfirm) {
                Button("Export My Data First") { showExportSheet = true }
                Button("Delete", role: .destructive) { confirmDeleteAccount() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your account and all workouts, nutrition logs, and health data. This can't be undone. You can export a copy of your data first.")
            }
            .sheet(isPresented: $showExportSheet) {
                NavigationStack {
                    DataExportView(userId: userId)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { showExportSheet = false }
                            }
                        }
                }
            }
            .alert(
                "Couldn't Delete Account",
                isPresented: .constant(auth.deleteAccountError != nil),
                actions: { Button("OK") { auth.deleteAccountError = nil } },
                message: { Text(auth.deleteAccountError ?? "") }
            )
            .alert(
                "Couldn't Save Settings",
                isPresented: Binding(
                    get: { settingsSaveError != nil },
                    set: { if !$0 { settingsSaveError = nil } }
                ),
                actions: { Button("OK") { settingsSaveError = nil } },
                message: { Text(settingsSaveError ?? "") }
            )
        }
    }

    private func confirmDeleteAccount() {
        Task {
            guard await auth.reauthenticateWithBiometrics() else { return }
            await auth.deleteAccount()
        }
    }

    private func refreshNotificationStatus() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        notifAuthStatus = settings.authorizationStatus
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    private func loadSharingPreferences() async {
        await profileService.load(userId: userId)
        let hasExplicitConsent = profileService.profile?.sharing_consent_at != nil
        shareWorkoutsOn = hasExplicitConsent && (profileService.profile?.share_workouts ?? false)
        shareMealsOn = hasExplicitConsent && (profileService.profile?.share_meals ?? false)
        shareSleepOn = hasExplicitConsent && (profileService.profile?.share_sleep ?? false)
    }

    private func settingsLink<Destination: View>(
        title: String,
        subtitle: String,
        icon: String,
        color: Color,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
            }
            .padding(.vertical, 3)
        }
        .listRowBackground(Color.white.opacity(0.055))
    }

    private func settingsExternalLink(
        title: String,
        subtitle: String,
        icon: String,
        color: Color,
        urlString: String
    ) -> some View {
        Button {
            if let url = URL(string: urlString) { UIApplication.shared.open(url) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
                    .frame(width: 32, height: 32)
                    .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.6))
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.white.opacity(0.055))
    }

    private func settingsPage<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) { content() }
                .padding(Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.xxl)
        }
        .atlasBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Health Section

    private var healthSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("APPLE HEALTH")

            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Apple Health")
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                        let hk = HealthKitService.shared
                        if hk.isAvailable {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Theme.readinessGreen)
                                    .frame(width: 7, height: 7)
                                Text("Connected")
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.readinessGreen)
                            }
                        } else {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Theme.textSecondary)
                                    .frame(width: 7, height: 7)
                                Text("Not Available")
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    Spacer()
                    Button {
                        Task { try? await HealthKitService.shared.requestAuthorization() }
                    } label: {
                        Text("Re-authorize")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(Theme.Spacing.md)
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
    }

    // MARK: - Notifications Section

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("NOTIFICATIONS")

            if notifAuthStatus == .notDetermined || notifAuthStatus == .provisional {
                NotificationRequestButton { status in
                    notifAuthStatus = status
                    if status == .authorized { notifService.scheduleAllIfAuthorized() }
                }
            }

            if notifAuthStatus == .denied {
                // System permission revoked — guide user to Settings
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "bell.slash.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Theme.textSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notifications Disabled")
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                        Text("Enable in iOS Settings → Atlas to receive check-ins and reminders.")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("Open")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    // Morning
                    notifToggleRow(
                        icon: "sun.horizon.fill",
                        color: .orange,
                        title: "Morning Check-in",
                        subtitle: morningOn ? "Daily at \(timeLabel(morningTime))" : "Disabled",
                        isOn: $morningOn,
                        showTimePicker: morningOn,
                        onTimeRowTap: { withAnimation(.easeInOut(duration: 0.2)) { morningPickerExpanded.toggle() } }
                    ) { notifService.morningEnabled = morningOn }

                    if morningOn && morningPickerExpanded {
                        VStack(spacing: 0) {
                            Divider().background(Theme.textSecondary.opacity(0.12)).padding(.leading, 56)
                            DatePicker("", selection: $morningTime, displayedComponents: .hourAndMinute)
                                .datePickerStyle(.wheel)
                                .labelsHidden()
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, Theme.Spacing.md)
                                .padding(.bottom, Theme.Spacing.xs)
                                .onChange(of: morningTime) { _, newTime in
                                    let c = Calendar.current
                                    notifService.morningHour   = c.component(.hour,   from: newTime)
                                    notifService.morningMinute = c.component(.minute, from: newTime)
                                }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Divider().background(Theme.textSecondary.opacity(0.15)).padding(.leading, 56)

                    // Evening
                    notifToggleRow(
                        icon: "fork.knife",
                        color: Theme.accent,
                        title: "Nutrition Reminder",
                        subtitle: eveningOn ? "At \(timeLabel(eveningTime)) if no meals logged" : "Disabled",
                        isOn: $eveningOn,
                        showTimePicker: eveningOn,
                        onTimeRowTap: { withAnimation(.easeInOut(duration: 0.2)) { eveningPickerExpanded.toggle() } }
                    ) { notifService.eveningEnabled = eveningOn }

                    if eveningOn && eveningPickerExpanded {
                        VStack(spacing: 0) {
                            Divider().background(Theme.textSecondary.opacity(0.12)).padding(.leading, 56)
                            DatePicker("", selection: $eveningTime, displayedComponents: .hourAndMinute)
                                .datePickerStyle(.wheel)
                                .labelsHidden()
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, Theme.Spacing.md)
                                .padding(.bottom, Theme.Spacing.xs)
                                .onChange(of: eveningTime) { _, newTime in
                                    let c = Calendar.current
                                    notifService.eveningHour   = c.component(.hour,   from: newTime)
                                    notifService.eveningMinute = c.component(.minute, from: newTime)
                                }
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    Divider().background(Theme.textSecondary.opacity(0.15)).padding(.leading, 56)

                    // Post-workout (no time picker)
                    notifToggleRow(
                        icon: "figure.strengthtraining.traditional",
                        color: Theme.accentLifting,
                        title: "Post-workout Prompt",
                        subtitle: "30 s after a new workout ends",
                        isOn: $postWorkoutOn,
                        showTimePicker: false,
                        onTimeRowTap: nil
                    ) { notifService.postWorkoutEnabled = postWorkoutOn }
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))

            // ── Social notifications ───────────────────────────────────
            sectionHeader("SOCIAL")

            VStack(spacing: 0) {
                notifToggleRow(
                    icon: "dumbbell.fill",
                    color: Theme.accentLifting,
                    title: "Friend Workouts",
                    subtitle: "When a friend finishes a workout",
                    isOn: $friendWorkoutsOn,
                    showTimePicker: false,
                    onTimeRowTap: nil
                ) { socialNotifService.friendWorkoutsEnabled = friendWorkoutsOn }

                Divider().background(Theme.textSecondary.opacity(0.15)).padding(.leading, 56)

                notifToggleRow(
                    icon: "fork.knife",
                    color: Theme.accent,
                    title: "Friend Meals",
                    subtitle: "When a friend logs food",
                    isOn: $friendMealsOn,
                    showTimePicker: false,
                    onTimeRowTap: nil
                ) { socialNotifService.friendMealsEnabled = friendMealsOn }

                Divider().background(Theme.textSecondary.opacity(0.15)).padding(.leading, 56)

                notifToggleRow(
                    icon: "person.badge.plus",
                    color: .blue,
                    title: "Friend Requests",
                    subtitle: "New requests and accepted connections",
                    isOn: $friendRequestsOn,
                    showTimePicker: false,
                    onTimeRowTap: nil
                ) { socialNotifService.friendRequestsEnabled = friendRequestsOn }
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            }
        }
    }

    // MARK: - Sharing Section (outbound privacy)

    private var sharingSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("SHARING WITH FRIENDS")

            VStack(spacing: 0) {
                notifToggleRow(
                    icon: "dumbbell.fill",
                    color: Theme.accentLifting,
                    title: "Share Workouts",
                    subtitle: "Let friends see your workouts and the weights you lift",
                    isOn: $shareWorkoutsOn,
                    showTimePicker: false,
                    onTimeRowTap: nil
                ) { persistSharing() }

                Divider().background(Theme.textSecondary.opacity(0.15)).padding(.leading, 56)

                notifToggleRow(
                    icon: "fork.knife",
                    color: Theme.accent,
                    title: "Share Meals",
                    subtitle: "Let friends see the meals you log and their nutrition",
                    isOn: $shareMealsOn,
                    showTimePicker: false,
                    onTimeRowTap: nil
                ) { persistSharing() }

                Divider().background(Theme.textSecondary.opacity(0.15)).padding(.leading, 56)

                notifToggleRow(
                    icon: "moon.zzz.fill",
                    color: Theme.accent,
                    title: "Share Sleep",
                    subtitle: "Share only your sleep duration, never HRV or resting heart rate",
                    isOn: $shareSleepOn,
                    showTimePicker: false,
                    onTimeRowTap: nil
                ) { persistSharing() }
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))

            Text("Sharing works only when both friends enable the same category. Either person can turn it off at any time.")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)
        }
    }

    private func persistSharing() {
        Task {
            do {
                try await ProfileService.shared.setSharing(
                    userId: userId,
                    shareWorkouts: shareWorkoutsOn,
                    shareMeals: shareMealsOn,
                    shareSleep: shareSleepOn
                )
            } catch {
                let profile = ProfileService.shared.profile
                let hasConsent = profile?.sharing_consent_at != nil
                shareWorkoutsOn = hasConsent && (profile?.share_workouts ?? false)
                shareMealsOn = hasConsent && (profile?.share_meals ?? false)
                shareSleepOn = hasConsent && (profile?.share_sleep ?? false)
                settingsSaveError = error.localizedDescription
            }
        }
    }

    private func notifToggleRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        isOn: Binding<Bool>,
        showTimePicker: Bool,
        onTimeRowTap: (() -> Void)?,
        onChange: @escaping () -> Void
    ) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(color.opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                if showTimePicker, let tap = onTimeRowTap {
                    Button {
                        tap()
                    } label: {
                        HStack(spacing: 3) {
                            Text(subtitle)
                                .font(Theme.Font.caption)
                                .foregroundStyle(Theme.accent)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.accent.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(Theme.accent)
                .onChange(of: isOn.wrappedValue) { _, _ in onChange() }
        }
        .padding(.vertical, Theme.Spacing.sm)
        .padding(.horizontal, Theme.Spacing.md)
    }

    // MARK: - About Section

    private var siriShortcutsSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("SIRI & SHORTCUTS")

            VStack(spacing: Theme.Spacing.sm) {
                SiriTipView(intent: LastWorkoutIntent())
                    .siriTipViewStyle(.dark)
                SiriTipView(intent: LogMealIntent())
                    .siriTipViewStyle(.dark)
                ShortcutsLink()
                    .shortcutsLinkStyle(.darkOutline)
                    .frame(maxWidth: .infinity)
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
    }

    // MARK: - About Section

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("ABOUT")

            VStack(spacing: 0) {
                HStack {
                    Text("Atlas")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(appVersion)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(Theme.Spacing.md)
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build   = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    // MARK: - Creator Section

    private var creatorSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("MADE BY")

            Button {
                if let url = URL(string: "https://www.instagram.com/bhagyeshsagole?igsh=aHBrbWNvMjVwanF6&utm_source=qr") {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "camera")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bhagyesh Sagole")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                        Text("@bhagyeshsagole")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.textSecondary.opacity(0.6))
                }
                .padding(Theme.Spacing.md)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
    }

    // MARK: - Sign Out Section

    private var signOutSection: some View {
        Button {
            Task { await auth.signOut() }
        } label: {
            Text("Sign Out")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.readinessRed)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Delete Account Section

    private var deleteAccountSection: some View {
        Button {
            showDeleteAccountConfirm = true
        } label: {
            if auth.isDeletingAccount {
                ProgressView().tint(Theme.readinessRed)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.sm)
            } else {
                Text("Delete Account")
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.readinessRed.opacity(0.7))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.sm)
            }
        }
        .buttonStyle(.plain)
        .disabled(auth.isDeletingAccount)
    }

    private func timeLabel(_ date: Date) -> String {
        let f = DateFormatter.cached(dateStyle: .none, timeStyle: .short)
        return f.string(from: date)
    }

    // MARK: - Section Header

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Spacing.xs)
    }
}

// MARK: - ProfileFormSection

private struct ProfileFormSection: View {

    let userId: UUID

    @State private var service = ProfileService.shared
    @State private var displayName: String = ""
    @State private var heightCmText: String = ""
    @State private var weightText: String = ""
    @State private var preferredUnit: String = "lb"
    @State private var preferredDistanceUnit: String = "km"
    @State private var didLoad: Bool = false
    @State private var isSaving: Bool = false
    @State private var savedFeedback: Bool = false
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("PROFILE")

            VStack(spacing: 0) {
                // Display Name
                formRow {
                    HStack {
                        Text("Name")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 80, alignment: .leading)
                        TextField("Your name", text: $displayName)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .multilineTextAlignment(.trailing)
                            .autocorrectionDisabled(true)
                    }
                }

                rowDivider

                // Height
                formRow {
                    HStack {
                        Text("Height")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 80, alignment: .leading)
                        Spacer()
                        TextField("e.g. 175", text: $heightCmText)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("cm")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                rowDivider

                // Weight
                formRow {
                    HStack {
                        Text("Weight")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 80, alignment: .leading)
                        Spacer()
                        TextField(preferredUnit == "kg" ? "e.g. 70" : "e.g. 155", text: $weightText)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text(preferredUnit)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                rowDivider

                // Unit Toggle
                formRow {
                    HStack {
                        Text("Weight Unit")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Picker("Weight Unit", selection: $preferredUnit) {
                            Text("lb").tag("lb")
                            Text("kg").tag("kg")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 100)
                        .tint(Theme.accent)
                    }
                }

                rowDivider

                // Distance unit toggle
                formRow {
                    HStack {
                        Text("Distance Unit")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Picker("Distance Unit", selection: $preferredDistanceUnit) {
                            Text("km").tag("km")
                            Text("mi").tag("mi")
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 100)
                        .tint(Theme.accent)
                    }
                }

                rowDivider

                // Save Button
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView().tint(Theme.accent)
                        } else if savedFeedback {
                            Label("Saved", systemImage: "checkmark")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.readinessGreen)
                        } else {
                            Text("Save Profile")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.accent)
                        }
                        Spacer()
                    }
                    .padding(.vertical, Theme.Spacing.sm)
                }
                .buttonStyle(.plain)
                .disabled(isSaving)

                if let saveError {
                    Text(saveError)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.bottom, Theme.Spacing.sm)
                }
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            await service.load(userId: userId)
            if let p = service.profile {
                displayName    = p.display_name
                heightCmText   = p.height_cm.map { formatDecimal($0) } ?? ""
                preferredUnit  = p.preferred_unit
                preferredDistanceUnit = p.preferred_distance_unit ?? "km"
                weightText     = p.weight_kg.map { formatWeight(kg: $0, unit: preferredUnit) } ?? ""
            }
        }
        .onChange(of: preferredUnit) { oldUnit, newUnit in
            guard oldUnit != newUnit else { return }
            guard let weightKg = parseWeightKg(from: weightText, unit: oldUnit) else { return }
            weightText = formatWeight(kg: weightKg, unit: newUnit)
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSaveRequested)) { _ in
            Task {
                if await save() {
                    NotificationCenter.default.post(
                        name: .settingsSaveCompleted,
                        object: SettingsSaveSection.profile.rawValue
                    )
                } else {
                    NotificationCenter.default.post(name: .settingsSaveFailed, object: saveError)
                }
            }
        }
    }

    private func save() async -> Bool {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            try await service.save(
                userId: userId,
                displayName: displayName.trimmingCharacters(in: .whitespaces),
                heightCm: Double(heightCmText),
                weightKg: parseWeightKg(from: weightText, unit: preferredUnit),
                preferredUnit: preferredUnit,
                preferredDistanceUnit: preferredDistanceUnit
            )
            savedFeedback = true
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                savedFeedback = false
            }
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    @ViewBuilder
    private func formRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
    }

    private var rowDivider: some View {
        Divider()
            .background(Theme.textSecondary.opacity(0.15))
            .padding(.leading, Theme.Spacing.md)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Spacing.xs)
    }

    private func formatDecimal(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(Int(value))
            : String(format: "%.1f", value)
    }

    private func formatWeight(kg: Double, unit: String) -> String {
        if unit == "lb" {
            return formatDecimal(kg * WeightConversion.lbPerKg)
        }
        return formatDecimal(kg)
    }

    private func parseWeightKg(from text: String, unit: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed) else { return nil }
        if unit == "lb" {
            return value * WeightConversion.kgPerLb
        }
        return value
    }
}

// MARK: - NutritionGoalsSection

private struct NutritionGoalsSection: View {

    let userId: UUID

    @State private var service = NutritionService.shared
    @State private var calorieText: String = ""
    @State private var proteinText: String = ""
    @State private var fiberText: String = ""
    @State private var didLoad: Bool = false
    @State private var isSaving: Bool = false
    @State private var savedFeedback: Bool = false
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("NUTRITION GOALS")

            VStack(spacing: 0) {
                // Calories
                formRow {
                    HStack {
                        Text("Daily Calories")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        TextField("2200", text: $calorieText)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("kcal")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                rowDivider

                // Protein
                formRow {
                    HStack {
                        Text("Daily Protein")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        TextField("160", text: $proteinText)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("g")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                rowDivider

                // Fiber (optional)
                formRow {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Daily Fiber")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.textSecondary)
                            Text("optional")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary.opacity(0.6))
                        }
                        Spacer()
                        TextField("30", text: $fiberText)
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 80)
                        Text("g")
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                rowDivider

                // Save
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Spacer()
                        if isSaving {
                            ProgressView().tint(Theme.accent)
                        } else if savedFeedback {
                            Label("Saved", systemImage: "checkmark")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.readinessGreen)
                        } else {
                            Text("Save Goals")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.accent)
                        }
                        Spacer()
                    }
                    .padding(.vertical, Theme.Spacing.sm)
                }
                .buttonStyle(.plain)
                .disabled(isSaving)

                if let saveError {
                    Text(saveError)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.bottom, Theme.Spacing.sm)
                }
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            await service.loadToday(userId: userId)
            if let g = service.goals {
                calorieText = "\(g.daily_calorie_target)"
                proteinText = "\(g.daily_protein_target_g)"
                fiberText   = g.daily_fiber_target_g.map { "\($0)" } ?? ""
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSaveRequested)) { _ in
            Task {
                if await save() {
                    NotificationCenter.default.post(
                        name: .settingsSaveCompleted,
                        object: SettingsSaveSection.goals.rawValue
                    )
                } else {
                    NotificationCenter.default.post(name: .settingsSaveFailed, object: saveError)
                }
            }
        }
    }

    private func save() async -> Bool {
        guard let cal = Int(calorieText), let pro = Int(proteinText) else {
            saveError = "Enter valid calorie and protein goals."
            return false
        }
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        do {
            try await service.saveGoals(
                userId: userId,
                calorieTarget: cal,
                proteinTargetG: pro,
                fiberTargetG: Int(fiberText)
            )
            savedFeedback = true
            Task {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                savedFeedback = false
            }
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    @ViewBuilder
    private func formRow<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
    }

    private var rowDivider: some View {
        Divider()
            .background(Theme.textSecondary.opacity(0.15))
            .padding(.leading, Theme.Spacing.md)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Spacing.xs)
    }
}

// MARK: - CoachConnectionSection

private struct CoachConnectionSection: View {

    let userId: UUID

    @State private var service = CoachService.shared
    @State private var codeText: String = ""
    @State private var didLoad = false

    private var codeInt: Int? {
        guard codeText.count == 6, let n = Int(codeText) else { return nil }
        return n
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("COACH")

            VStack(spacing: 0) {
                if service.isLoading {
                    HStack {
                        ProgressView().tint(Theme.accent)
                        Spacer()
                    }
                    .padding(Theme.Spacing.md)

                } else if let conn = service.connection {
                    connectedRow(conn)

                } else {
                    connectForm
                }
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            await service.loadConnection(athleteId: userId)
        }
    }

    // MARK: Connected / Pending

    @ViewBuilder
    private func connectedRow(_ conn: CoachConnection) -> some View {
        let isPending = conn.status == "pending"
        HStack(spacing: Theme.Spacing.sm) {
            ZStack {
                Circle()
                    .fill(isPending ? Theme.accentRunning.opacity(0.15) : Theme.readinessGreen.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: isPending ? "clock.fill" : "person.badge.checkmark.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isPending ? Theme.accentRunning : Theme.readinessGreen)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(conn.coach?.full_name ?? conn.coach?.email ?? "Coach")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                Text(isPending ? "Request pending, waiting for approval" : "Connected · sharing your data")
                    .font(Theme.Font.caption)
                    .foregroundStyle(isPending ? Theme.accentRunning : Theme.readinessGreen)
            }

            Spacer()

            if service.isSubmitting {
                ProgressView().tint(Theme.textSecondary)
            } else {
                Button {
                    Task { await service.disconnect(athleteId: userId) }
                } label: {
                    Text(isPending ? "Cancel" : "Remove")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(Theme.Spacing.md)
    }

    // MARK: Connect form

    private var connectForm: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "person.badge.plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect to Coach")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Enter your coach's 6-digit code")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
            .padding(Theme.Spacing.md)

            Divider()
                .background(Theme.textSecondary.opacity(0.15))
                .padding(.leading, Theme.Spacing.md)

            HStack(spacing: Theme.Spacing.sm) {
                TextField("000 000", text: $codeText)
                    .font(.system(size: 22, weight: .bold, design: .monospaced))
                    .foregroundStyle(Theme.textPrimary)
                    .tint(Theme.accent)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .onChange(of: codeText) { _, new in
                        let digits = new.filter(\.isNumber)
                        codeText = String(digits.prefix(6))
                    }

                Button {
                    guard let code = codeInt else { return }
                    Task { await service.connect(athleteId: userId, coachCode: code) }
                } label: {
                    Group {
                        if service.isSubmitting {
                            ProgressView().tint(Theme.textPrimary)
                        } else {
                            Text("Connect")
                                .font(Theme.Font.headline)
                                .foregroundStyle(codeInt == nil ? Theme.textSecondary : Theme.textPrimary)
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.xs)
                }
                .buttonStyle(.glassProminent)
                .tint(codeInt == nil ? Theme.textSecondary.opacity(0.3) : Theme.accent)
                .disabled(codeInt == nil || service.isSubmitting)
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)

            if let err = service.errorMessage {
                Divider()
                    .background(Theme.textSecondary.opacity(0.15))
                    .padding(.leading, Theme.Spacing.md)
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.readinessRed)
                    Text(err)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                    Spacer()
                }
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.bottom, Theme.Spacing.sm)
            }
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Spacing.xs)
    }
}

// MARK: - HomeTrackingSection

private struct HomeTrackingSection: View {

    @Environment(UserPreferences.self) private var prefs

    @State private var showAddType = false
    @State private var editingEntry: TrackedWorkoutEntry? = nil

    private var availableToAdd: [WorkoutTrackType] {
        let used = Set(prefs.trackedWorkoutEntries.map(\.type))
        return WorkoutTrackType.allCases.filter { !used.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            sectionHeader("HOME SCREEN TRACKING")

            VStack(spacing: 0) {
                ForEach(Array(prefs.trackedWorkoutEntries.enumerated()), id: \.element.id) { idx, entry in
                    entryRow(entry: entry, idx: idx)
                    if idx < prefs.trackedWorkoutEntries.count - 1 {
                        rowDivider
                    }
                }

                if !availableToAdd.isEmpty {
                    if !prefs.trackedWorkoutEntries.isEmpty { rowDivider }
                    addTypeButton
                }
            }
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))

            Text("Choose which workout types appear in the home screen pill and set weekly targets.")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary.opacity(0.7))
                .padding(.horizontal, Theme.Spacing.xs)
        }
        .confirmationDialog("Add Workout Type", isPresented: $showAddType, titleVisibility: .visible) {
            ForEach(availableToAdd) { type in
                Button(type.displayName) {
                    prefs.trackedWorkoutEntries.append(
                        TrackedWorkoutEntry(type: type, weeklyTarget: 3)
                    )
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func entryRow(entry: TrackedWorkoutEntry, idx: Int) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(entry.type.color.opacity(0.15))
                    .frame(width: 34, height: 34)
                Image(systemName: entry.type.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(entry.type.color)
            }

            Text(entry.type.displayName)
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textPrimary)

            Spacer()

            // Weekly target stepper
            HStack(spacing: 8) {
                Button {
                    if prefs.trackedWorkoutEntries[idx].weeklyTarget > 1 {
                        prefs.trackedWorkoutEntries[idx].weeklyTarget -= 1
                    }
                } label: {
                    Image(systemName: "minus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)

                Text("\(entry.weeklyTarget)x")
                    .font(Theme.Font.rounded(15, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .frame(width: 30, alignment: .center)
                    .monospacedDigit()

                Button {
                    if prefs.trackedWorkoutEntries[idx].weeklyTarget < 14 {
                        prefs.trackedWorkoutEntries[idx].weeklyTarget += 1
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
            }

            // Remove button
            Button {
                prefs.trackedWorkoutEntries.remove(at: idx)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, Theme.Spacing.sm)
    }

    private var addTypeButton: some View {
        Button {
            showAddType = true
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.accent.opacity(0.12))
                        .frame(width: 34, height: 34)
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                Text("Add Workout Type")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.accent)
                Spacer()
            }
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
        }
        .buttonStyle(.plain)
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, Theme.Spacing.xs)
    }

    private var rowDivider: some View {
        Divider()
            .background(Theme.textSecondary.opacity(0.15))
            .padding(.leading, Theme.Spacing.md)
    }
}
