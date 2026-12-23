import SwiftUI

struct Welcome: View {
    var sessionExpired = false
    @State private var acknowledgedExpiry = false
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var sizeClass
    @ScaledMetric(relativeTo: .largeTitle) private var titleSize = 68.0
    @State private var emailPresented = false
    @AccessibilityFocusState private var failed: Bool

    private typealias Space = AtlasDesign.Space
    private typealias Layout = AtlasDesign.Layout

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: Space.group) {
                        Spacer(minLength: 0)
                        AtlasRing(diameter: diameter(in: proxy.size))
                        VStack(spacing: Space.tight) {
                            Text("Atlas")
                                .font(.system(size: titleSize, weight: .bold, design: .serif))
                                .accessibilityAddTraits(.isHeader)
                            if showExpiry {
                                AccessNotice(message: String(localized: "Your session ended. Sign in again."), failed: true)
                                    .accessibilityIdentifier("entry.expired")
                                    .accessibilityFocused($failed)
                            } else {
                                Text("Log workouts and meals, and track your recovery.")
                                    .font(.title3)
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: type.isAccessibilitySize ? .infinity : 310)
                            }
                        }
                        Spacer(minLength: Space.inset)
                        actions
                    }
                    .padding(.horizontal, Layout.gutter(for: sizeClass))
                    .padding(.vertical, Space.group)
                    .frame(maxWidth: Layout.formWidth, minHeight: proxy.size.height)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .background(AtlasDesign.Ink.background)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $emailPresented) {
                EmailAccess()
            }
        }
    }

    private func diameter(in size: CGSize) -> CGFloat {
        let compact = type.isAccessibilitySize || (showExpiry && size.height < 720)
        return min(size.height * (compact ? 0.14 : 0.22), AtlasRing.diameter)
    }

    private var showExpiry: Bool {
        sessionExpired && !acknowledgedExpiry && !auth.isLoading && auth.errorMessage == nil
    }

    private var actions: some View {
        VStack(spacing: Space.related) {
            if auth.isLoading && !emailPresented {
                ProgressView("Signing in…").accessibilityElement(children: .combine)
            }
            if let error = auth.errorMessage, !emailPresented {
                AccessNotice(message: error, failed: true)
                    .accessibilityIdentifier("entry.apple.error")
                    .accessibilityFocused($failed)
            }
            AppleSignIn()

            Button {
                auth.errorMessage = nil
                auth.passwordResetMessage = nil
                acknowledgedExpiry = true
                emailPresented = true
            } label: {
                if type.isAccessibilitySize {
                    Text("Continue with Email")
                        .padding(.horizontal, Space.tight)
                } else {
                    Label("Continue with Email", systemImage: "envelope")
                }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .secondary))
        }
        .disabled(auth.isLoading)
        .onChange(of: auth.errorMessage, initial: true) { _, message in
            failed = !emailPresented && (showExpiry || message != nil)
        }
    }
}
