import Auth
import HealthKit
import SwiftUI

struct PermissionFlow: View {
    enum Step { case health, about, background, notifications }

    let account: UUID
    @Environment(AuthViewModel.self) private var auth
    @Environment(AthleteSession.self) private var session: AthleteSession?
    @State private var step = firstStep(healthAvailable: HealthKitService.shared.isAvailable)

    static func firstStep(healthAvailable: Bool) -> Step {
        healthAvailable ? .health : .about
    }

    private var stores: AthleteStores? { session?.stores?.account == account ? session?.stores : nil }

    var body: some View {
        Group {
            switch step {
            case .health:
                HealthPrimer {
                    guard step == .health, current else { return }
                    Task {
                        await stores?.preferences.fillFromHealth()
                        guard step == .health, current else { return }
                        step = AboutPrimer.isNeeded(stores) ? .about : afterAbout
                    }
                }
            case .about:
                if let stores { AboutPrimer(stores: stores, onContinue: leaveAbout) } else { AtlasRoom().onAppear(perform: leaveAbout) }
            case .background:
                if let stores { BackgroundPrimer(stores: stores, onContinue: leaveBackground) } else { AtlasRoom().onAppear(perform: leaveBackground) }
            case .notifications:
                NotificationPrimer(onContinue: finish)
            }
        }
        // An answer from another phone arrives before the page asks for it again.
        .task { await stores?.records.refresh() }
    }

    private func leaveAbout() {
        guard step == .about, current else { return }
        step = afterAbout
    }

    private var afterAbout: Step { BackgroundPrimer.isNeeded(stores) ? .background : .notifications }

    private func leaveBackground() {
        guard step == .background, current else { return }
        step = .notifications
    }

    private var current: Bool {
        guard case .authenticated(let user) = auth.authState else { return false }
        return user.id == account && !auth.onboardingComplete
    }

    private func finish() {
        guard current, step == .notifications else { return }
        auth.onboardingComplete = true
    }
}

struct HealthPrimer: View {
    let onContinue: () -> Void
    @State private var requesting = false
    @State private var failed = false
    @AccessibilityFocusState private var speakFailure: Bool

    var body: some View {
        PermissionPage(picture: .fromHealth(Look.shared.palette), title: "Apple Health",
                       introduction: "Choose what Atlas can read. Atlas saves imported workouts, daily health measurements and the facts about you to your account.") {
            PermissionDetail("Recovery", icon: "waveform.path.ecg", role: .hrv,
                             text: "Sleep, resting heart rate and heart rate variability help estimate your readiness to train.")
            PermissionDetail("Workouts", icon: "figure.run", role: .training,
                             text: "Import workouts from Apple Watch, including distance, speed and running power.")
            PermissionDetail("Daily activity", icon: "figure.walk", role: .goalStep,
                             text: "See your steps and active calories for the day.")
            PermissionDetail("About you", icon: "person", role: .goalStep,
                             text: "Your sex, date of birth and height set the colors, rankings and safe weight goals.")
            PermissionDetail("Health trends", icon: "scalemass", role: .energy,
                             text: "Follow changes in weight, breathing rate and cardio fitness.")
        } note: {
            Text("You can change access in the Health app at any time.")
        } actions: {
            if failed {
                AccessNotice(message: String(localized: "Atlas couldn’t open Health. Try again or skip this step."), failed: true)
                    .accessibilityFocused($speakFailure)
            }
            Button {
                failed = false
                requesting = true
            } label: {
                Text(requesting ? "Waiting for Health…" : "Connect Health")
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: requesting))
            .accessibilityIdentifier("health.connect")
            Button("Skip for now", action: onContinue)
                .buttonStyle(AtlasActionStyle(emphasis: .secondary))
                .accessibilityIdentifier("health.skip")
        }
        .disabled(requesting)
        .task(id: requesting) {
            guard requesting else { return }
            do {
                try await HealthKitService.shared.requestAuthorization()
            } catch let error as HKError where [.errorUserCanceled, .errorAuthorizationDenied, .errorHealthDataUnavailable].contains(error.code) {
                // A decision to share nothing also completes this step.
            } catch {
                guard !Task.isCancelled else { return }
                requesting = false
                failed = true
                speakFailure = true
                return
            }
            guard !Task.isCancelled else { return }
            onContinue()
        }
    }
}

extension DotPicture {
    /// A day on which everything went well, for pages that explain the app.
    static func sample(_ palette: DotPalette) -> DotPicture {
        .pentagon(size: 9, core: 4, parts: [.init(.sleep, 1), .init(.energy, 0.7), .init(.protein, 0.8), .init(.training, 1), .init(.goalStep, 0.5)], body: [.init(.hrv, 1), .init(.breathing, 1), .init(.pulse, 1)], palette: palette)
    }

    /// The parts of a day that fill without typing when Health is connected: sleep, training and the body in the middle.
    static func fromHealth(_ palette: DotPalette) -> DotPicture {
        .pentagon(size: 9, core: 4, parts: [.init(.sleep, 1), .init(.energy, 0), .init(.protein, 0), .init(.training, 1), .init(.goalStep, 0)], body: [.init(.hrv, 1), .init(.breathing, 1), .init(.pulse, 1)], palette: palette)
    }

    /// The 24 hours of a day with the times at which Atlas may write.
    static func reminders(_ hours: [Int], palette: DotPalette) -> DotPicture {
        grid(columns: 48, rows: 6, palette: palette) { x, _ in .init(.sleep, lit: hours.contains(x / 2) ? 1 : 0) }
    }
}

struct PermissionPage<Details: View, Note: View, Actions: View>: View {
    let picture: DotPicture
    let title: LocalizedStringKey
    let introduction: LocalizedStringKey
    /// Long pages keep their buttons in view at every text size.
    var keepsActions = false
    @ViewBuilder let details: () -> Details
    @ViewBuilder let note: () -> Note
    @ViewBuilder let actions: () -> Actions

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height
    private var scrollChoices: Bool { !keepsActions && (type.isAccessibilitySize || height == .compact) }
    private typealias Space = AtlasDesign.Space
    private var gutter: CGFloat { AtlasDesign.Layout.gutter(for: width) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.group) {
                if !type.isAccessibilitySize, height != .compact { DotView(picture: picture).frame(maxWidth: .infinity, maxHeight: 170).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(title)
                        .font(AtlasDesign.TypeStyle.masthead)
                        .accessibilityAddTraits(.isHeader)
                    Text(introduction)
                }
                VStack(alignment: .leading, spacing: 0, content: details)
                note().font(AtlasDesign.TypeStyle.support)
                if scrollChoices { choices }
            }
            .frame(maxWidth: AtlasDesign.Layout.formWidth, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.vertical, Space.group)
            .frame(maxWidth: .infinity)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            if !scrollChoices {
                choices.padding(.horizontal, gutter).padding(.vertical, Space.related).frame(maxWidth: .infinity)
                    // Light and dark tiles pass below, so the words on these buttons need a ground of their own.
                    .background { if keepsActions { Look.shared.room.base.color.ignoresSafeArea().overlay(alignment: .top) { AtlasDesign.Ink.rule.frame(height: 0.5) } } }
            }
        }
        .atlasRoom()
    }

    private var choices: some View {
        // Beside each other on a phone held sideways, where height is short.
        (height == .compact ? AnyLayout(HStackLayout(spacing: Space.tight)) : AnyLayout(VStackLayout(spacing: Space.tight))) { actions() }
            .frame(maxWidth: AtlasDesign.Layout.formWidth)
    }
}

struct PermissionDetail: View {
    let title: LocalizedStringKey
    let icon: String
    let role: DotRole
    let text: LocalizedStringKey
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ title: LocalizedStringKey, icon: String, role: DotRole, text: LocalizedStringKey) { (self.title, self.icon, self.role, self.text) = (title, icon, role, text) }

    var body: some View {
        HStack(alignment: .top, spacing: AtlasDesign.Space.related) {
            if !type.isAccessibilitySize { PartBadge(role: role, symbol: icon) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(text).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.supporting(contrast))
            }
        }
        .padding(.vertical, AtlasDesign.Space.related)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5) }
        .accessibilityElement(children: .combine)
    }
}
