import Auth
import HealthKit
import SwiftUI

struct PermissionFlow: View {
    enum Step { case health, notifications }

    let account: UUID
    @Environment(AuthViewModel.self) private var auth
    @State private var step = firstStep(healthAvailable: HealthKitService.shared.isAvailable)

    static func firstStep(healthAvailable: Bool) -> Step {
        healthAvailable ? .health : .notifications
    }

    var body: some View {
        switch step {
        case .health:
            HealthPrimer {
                guard step == .health, current else { return }
                step = .notifications
            }
        case .notifications:
            NotificationPrimer(onContinue: finish)
        }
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
        PermissionPage(title: "Apple Health",
                       introduction: "Choose what Atlas can read. Atlas saves imported workouts and daily health measurements to your account.") {
            PermissionDetail("Recovery", icon: "heart.text.square",
                             text: "Sleep, resting heart rate and heart rate variability help estimate your readiness to train.")
            Divider()
            PermissionDetail("Workouts", icon: "figure.run",
                             text: "Import workouts from Apple Watch, including distance, speed and running power.")
            Divider()
            PermissionDetail("Daily activity", icon: "figure.walk",
                             text: "See your steps and active calories for the day.")
            Divider()
            PermissionDetail("Health trends", icon: "chart.xyaxis.line",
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

struct PermissionPage<Details: View, Note: View, Actions: View>: View {
    let title: LocalizedStringKey
    let introduction: LocalizedStringKey
    @ViewBuilder let details: () -> Details
    @ViewBuilder let note: () -> Note
    @ViewBuilder let actions: () -> Actions

    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.verticalSizeClass) private var height
    private var scrollChoices: Bool { type.isAccessibilitySize || height == .compact }
    private typealias Space = AtlasDesign.Space
    private var gutter: CGFloat { AtlasDesign.Layout.gutter(for: width) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.group) {
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(title)
                        .font(AtlasDesign.TypeStyle.masthead)
                        .accessibilityAddTraits(.isHeader)
                    Text(introduction)
                }
                VStack(alignment: .leading, spacing: Space.related, content: details)
                note().font(AtlasDesign.TypeStyle.support)
                if scrollChoices { choices }
            }
            .frame(maxWidth: AtlasDesign.Layout.formWidth, alignment: .leading)
            .padding(.horizontal, gutter)
            .padding(.vertical, Space.group)
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !scrollChoices {
                choices
                    .padding(.horizontal, gutter)
                    .padding(.vertical, Space.related)
                    .frame(maxWidth: .infinity)
                    .background(AtlasDesign.Ink.background)
            }
        }
        .background(AtlasDesign.Ink.background)
    }

    private var choices: some View {
        VStack(spacing: Space.tight, content: actions)
            .frame(maxWidth: AtlasDesign.Layout.formWidth)
    }
}

struct PermissionDetail: View {
    let title: LocalizedStringKey
    let icon: String
    let text: LocalizedStringKey
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorSchemeContrast) private var contrast

    init(_ title: LocalizedStringKey, icon: String, text: LocalizedStringKey) {
        self.title = title
        self.icon = icon
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: AtlasDesign.Space.related) {
            if !type.isAccessibilitySize {
                Image(systemName: icon)
                    .frame(width: AtlasDesign.Space.section)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                Text(title).font(.headline)
                Text(text)
                    .font(AtlasDesign.TypeStyle.support)
                    .foregroundStyle(AtlasDesign.Ink.prompt(contrast))
            }
        }
        .accessibilityElement(children: .combine)
    }
}
