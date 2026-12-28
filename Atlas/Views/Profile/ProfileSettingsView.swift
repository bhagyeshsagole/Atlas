import SwiftUI
import Auth

/// Everything a person can change, in plain rows.
struct ProfileSettingsView: View {
    let userId: UUID
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var asksDeletion = false
    @State private var exports = false
    @State private var replaysIntro = false

    private var stores: AthleteStores? { AthleteSession.shared.stores.flatMap { $0.account == userId ? $0 : nil } }

    var body: some View {
        NavigationStack {
            AtlasPage {
                you
                training
                data
                app
                about
                account
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(isPresented: $replaysIntro) { ShowcasePage(replay: true) { replaysIntro = false } }
            .sheet(isPresented: $exports) {
                NavigationStack { DataExportView(userId: userId).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { exports = false } } } }
                    .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .alert("Delete your account?", isPresented: $asksDeletion) {
                Button("Export my data first") { exports = true }
                Button("Delete", role: .destructive) { Task { if await auth.reauthenticateWithBiometrics() { await auth.deleteAccount() } } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("This deletes your account with all workouts, meals and health data for good. You can export a copy first.") }
            .alert("Couldn’t delete your account", isPresented: .constant(auth.deleteAccountError != nil)) {
                Button("OK") { auth.deleteAccountError = nil }
            } message: { Text(auth.deleteAccountError ?? "") }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private func link<Page: View>(_ title: String, _ detail: String? = nil, value: String? = nil, @ViewBuilder page: @escaping () -> Page) -> some View {
        NavigationLink { page() } label: { AtlasRow(title, detail: detail, value: value, opens: true) }.buttonStyle(PressStyle())
    }

    private var you: some View {
        AtlasSection("You") {
            VStack(spacing: 0) {
                link("Profile", "Name, measurements and units") { ProfileForm(userId: userId) }
                if let stores {
                    link("About you", "Sex, year of birth and height") { AboutYouPage(stores: stores) }
                }
                link("Food", "Daily targets") { FoodSettings(account: userId) }
                link("Coach", "Connection and access") { AtlasPage { CoachConnectionSection(userId: userId) }.navigationTitle("Coach").navigationBarTitleDisplayMode(.inline) }
            }
        }
    }

    private var training: some View {
        AtlasSection("Training") {
            VStack(spacing: 0) {
                if let stores { link("Sports you do", "Choose which sports appear") { SportsSettings(today: stores.today) } }
                link("Weekly targets and equipment", "Kinds of workouts, gyms, plates and grades") { TrainingSettings(account: userId) }
                if let stores, stores.sharing.scope.canEdit {
                    link("Race season", "Add races and plan your training") { SeasonPage(stores: stores) }
                    link("Converters", "Units, rep targets, grades and swim times") { TrainingConverters(stores: stores) }
                    link("Extras", "Choose what appears after training") { HighlightsPage(stores: stores) }
                }
            }
        }
    }

    private var data: some View {
        AtlasSection("Devices and data") {
            VStack(spacing: 0) {
                link("Apple Health and devices", "Apple Watch and everything else that writes to Health") { DeviceSettings(account: userId) }
                if let stores {
                    link("WHOOP", value: whoop(stores)) { WhoopPage(stores: stores) }
                    link("Atlas chat", "What a message may send, and past conversations", value: stores.ask.askingAllowed == nil ? "Off" : "On") { AskChoices(stores: stores) }
                    link("Assistants", "Let Claude or another assistant read your data") { AssistantsPage(stores: stores) }
                }
                link("Privacy and sharing", "What friends can see") { PrivacySettings(account: userId) }
                if let stores { link("Waiting changes", "What is saved on this phone only", value: stores.sync.waiting > 0 ? stores.sync.waiting.formatted() : nil) { WaitingChanges(sync: stores.sync) } }
                link("Export my data", "Download a copy") { DataExportView(userId: userId) }
            }
        }
    }

    private func whoop(_ stores: AthleteStores) -> String? {
        switch stores.wearable.connection {
        case .connected: "Connected"
        case .needsSignIn: "Sign in again"
        case .notConnected: "Not connected"
        default: nil
        }
    }

    private var app: some View {
        AtlasSection("App") {
            VStack(spacing: 0) {
                if let stores { link("Background", "The color behind every page", value: Look.shared.backdrop.name) { BackgroundPage(preferences: stores.preferences) } }
                link("Notifications", "Reminders and friend activity") { NotificationSettings(account: userId) }
                link("Feel", "Haptics and the screen during training") { FeelSettings() }
                link("Siri and shortcuts", "Voice commands and actions") { SiriSettings() }
            }
        }
    }

    private var about: some View {
        AtlasSection("About") {
            VStack(spacing: 0) {
                link("Send feedback", "Report a bug or suggest something") { FeedbackFormView(userId: userId) }
                Button { replaysIntro = true } label: { AtlasRow("Replay intro", detail: "See what Atlas can do", opens: true) }.accessibilityIdentifier("showcase.replay")
                web("Help and contact", Config.supportURL)
                web("Privacy policy", Config.privacyPolicyURL)
                web("Terms of service", Config.termsOfServiceURL)
                link("About Atlas") { AboutPage() }
            }
            .buttonStyle(PressStyle())
        }
    }

    private func web(_ title: String, _ address: String) -> some View {
        Button { if let url = URL(string: address) { openURL(url) } } label: { AtlasRow(title, opens: true) }.accessibilityAddTraits(.isLink)
    }

    private var account: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Button("Sign out") { Task { await auth.signOut() } }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
            Button("Delete account", role: .destructive) { asksDeletion = true }.buttonStyle(AtlasActionStyle(emphasis: .secondary, showsProgress: auth.isDeletingAccount)).disabled(auth.isDeletingAccount)
        }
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
            .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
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
                    .font(Theme.Font.rounded(15, weight: .semibold))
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
                        .font(Theme.Font.rounded(15, weight: .semibold))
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
                    .font(Theme.Font.rounded(22, weight: .bold))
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
                        .font(Theme.Font.rounded(12))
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
