import SwiftUI

/// The session owner lives above this view. Build the tab hierarchy only for
/// the confirmed account and never animate its removal over another screen.
struct LaunchGate<Content: View>: View {
    @Environment(AuthViewModel.self) private var auth
    @State private var intro: IntroHistory
    @ViewBuilder let content: () -> Content
    #if DEBUG
    @State private var preview = IntroLaunch.preview
    #endif

    init(history: IntroHistory = .deviceHistory(), @ViewBuilder content: @escaping () -> Content) {
        _intro = State(initialValue: history)
        self.content = content
    }

    var body: some View {
        Group {
            #if DEBUG
            if let preview {
                ShowcasePage(launch: preview) { self.preview = nil }
            } else {
                entry
            }
            #else
            entry
            #endif
        }.atlasRoom()
    }

    private var entry: some View {
        Group {
            if auth.recoveryOwner != nil {
                // The password sheet owns the session until dismissal.
                LaunchMark()
            } else {
                switch auth.entry {
                case .restoring, .unreachable:
                    SessionCheck(unreachable: auth.entry == .unreachable)
                case .welcome:
                    Welcome(sessionExpired: auth.sessionRefused)
                case .permissions(let account):
                    PermissionFlow(account: account).id(account)
                case .signedIn(let account):
                    if intro.needsIntro(auth.entry) {
                        ShowcasePage { intro.finish(account) }.id(account)
                    } else {
                        content().id(account)
                    }
                }
            }
        }
        .onChange(of: auth.recoveryOwner == nil ? auth.entry : nil, initial: true) { _, entry in
            if let entry { intro.settle(entry, recovering: auth.recoveryOwner != nil) }
        }
    }
}

/// Match the size and full-screen position of the system launch image.
struct LaunchMark: View {
    var body: some View {
        Image(.launchLogo)
            .accessibilityLabel("Opening Atlas")
            .accessibilityIdentifier("launch.mark")
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
            .openingGround()
    }
}

extension View {
    /// Atlas opens white with the black ring on every background, the same as the picture iOS shows before the app runs.
    func openingGround(_ isOpening: Bool = true) -> some View {
        background { if isOpening { Color.white.ignoresSafeArea() } }
            .foregroundStyle(isOpening ? .black : AtlasDesign.Ink.primary)
            // The clock and the battery above it stay black too.
            .preferredColorScheme(isOpening ? .light : nil)
    }
}

private struct SessionCheck: View {
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var stage: LaunchStatus.Stage?
    @State private var attempt = 0
    @State private var signingOut = false
    let unreachable: Bool

    var body: some View {
        Group {
            if let status = unreachable ? .unreachable : stage {
                LaunchStatus(stage: status, signingOut: signingOut) {
                    stage = .checking
                    attempt += 1
                    Task { await auth.restoreSession() }
                } signOut: {
                    signingOut = true
                    Task {
                        await auth.signOut()
                        signingOut = false
                    }
                }
            } else {
                LaunchMark()
            }
        }
        .onChange(of: phase) { _, next in
            // Protected data may have become available since the last check.
            guard next == .active, !signingOut, unreachable else { return }
            Task {
                guard !signingOut, auth.entry == .unreachable else { return }
                await auth.restoreSession()
            }
        }
        .task(id: unreachable ? nil : attempt) {
            guard !unreachable else {
                stage = .checking
                return
            }
            // Fast launches need no minimum display time. This timer never
            // decides whether the session is valid or cancels a slow request.
            do {
                try await Task.sleep(for: .seconds(1))
                stage = .checking
                try await Task.sleep(for: .seconds(9))
                stage = .delayed
            } catch { return }
        }
    }
}

struct LaunchStatus: View {
    enum Stage { case checking, delayed, unreachable }
    let stage: Stage
    var signingOut = false
    let retry: () -> Void
    let signOut: () -> Void

    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirming = false
    @AccessibilityFocusState private var readingStatus: Bool

    private typealias Space = AtlasDesign.Space
    private var checking: Bool { stage == .checking }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: Space.group) {
                    Spacer(minLength: 0)
                    AtlasRing(diameter: min(proxy.size.height * (type.isAccessibilitySize ? 0.14 : 0.22),
                                            AtlasRing.diameter), color: checking ? .black : nil)
                    if checking {
                        let layout = type.isAccessibilitySize
                            ? AnyLayout(VStackLayout(spacing: Space.related))
                            : AnyLayout(HStackLayout(spacing: Space.related))
                        layout {
                            if !reduceMotion {
                                ProgressView()
                                    .tint(.black)
                                    .accessibilityHidden(true)
                            }
                            Text("Checking your account…")
                                .font(AtlasDesign.TypeStyle.prose)
                                .multilineTextAlignment(.center)
                                .accessibilityFocused($readingStatus)
                                .accessibilityIdentifier("launch.progress")
                        }
                    } else {
                        explanation
                    }
                    Spacer(minLength: Space.inset)
                    if !checking { actions }
                }
                .padding(.vertical, Space.group)
                .padding(.horizontal, AtlasDesign.Layout.gutter(for: width))
                .frame(maxWidth: AtlasDesign.Layout.formWidth, minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .openingGround(checking)
        .atlasRoom()
        .onChange(of: stage, initial: true) { _, _ in
            confirming = false
            readingStatus = true
        }
    }

    private var explanation: some View {
        VStack(spacing: Space.related) {
            Text(stage == .delayed ? "Still connecting" : "Can’t reach Atlas")
                .font(AtlasDesign.TypeStyle.masthead)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($readingStatus)
                .accessibilityIdentifier("launch.status")
            Text(stage == .delayed
                 ? "You can keep waiting or try again."
                 : "Check your connection and try again.")
                .font(AtlasDesign.TypeStyle.prose)
                .frame(maxWidth: type.isAccessibilitySize ? .infinity : 320)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        VStack(spacing: Space.related) {
            Button("Try again", action: retry)
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
                .accessibilityIdentifier("launch.retry")
            Button(signingOut ? "Signing out…" : "Sign out") { confirming = true }
                .buttonStyle(AtlasActionStyle(emphasis: .secondary, showsProgress: signingOut))
                .accessibilityIdentifier("launch.signout")
                .confirmationDialog("Sign out of Atlas?", isPresented: $confirming, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive, action: signOut)
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("You’ll need an internet connection to sign in again.")
                }
        }
        .disabled(signingOut)
    }
}
