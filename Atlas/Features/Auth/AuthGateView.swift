import SwiftUI

struct AuthGateView: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var usernameStore: UsernameStore

    var body: some View {
        Group {
            // Show splash while restoring session (prevents login flash on cold launch)
            if authStore.isRestoring && !authStore.isAuthenticated {
                SplashRestoreView()
            } else if authStore.isAuthenticated == false {
                AuthLandingView()
            } else if authStore.lastProfileRefreshSucceeded && (authStore.username?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                UsernameCompletionView()
            } else if authStore.needsOnboarding {
                TrainingProfileOnboardingView { }
            } else {
                ContentView()
                    .task {
                        #if DEBUG
                        print("[BOOT] main UI appeared (AuthGate)")
                        #endif
                    }
            }
        }
        .task {
            authStore.startIfNeeded()
        }
        .atlasBackgroundTheme(.auth)
        .onChange(of: authStore.username) { _, newValue in
            if let newValue, newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                usernameStore.username = newValue
                usernameStore.dismissedPrompt = true
            }
        }
    }
}

private struct ProfileLoadingView: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .tint(.primary)
                Text("Loading profile…")
                    .appFont(.body)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct SplashRestoreView: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.95)
                .ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Atlas")
                    .font(.system(size: 42, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.9))
            }
        }
    }
}

private struct UsernameCompletionView: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var usernameStore: UsernameStore
    @State private var input: String = ""
    @State private var statusText: String?
    @State private var isSaving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Complete your profile")
                        .appFont(.brand)
                        .foregroundStyle(.primary)
                    Text("Choose a username to finish setup.")
                        .appFont(.title3, weight: .semibold)
                        .foregroundStyle(.primary)
                        .opacity(0.9)
                }

                GlassInputRow(
                    title: "Username",
                    placeholder: "atlas_user",
                    text: $input,
                    icon: "person.fill",
                    isSecure: false,
                    keyboard: .asciiCapable,
                    onSubmit: { Task { await save() } }
                )

                Button {
                    Haptics.playLightTap()
                    Task { await save() }
                } label: {
                    HStack {
                        if isSaving { ProgressView().tint(.primary) }
                        Text("Save Username")
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .atlasGlassCard()
                }
                .disabled(isSaving || !isValid)

                if let statusText {
                    Text(statusText)
                        .appFont(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                Spacer(minLength: 120)
            }
            .padding(.horizontal, AppStyle.screenHorizontalPadding)
            .padding(.top, AppStyle.screenTopPadding + AppStyle.headerTopPadding)
            .padding(.bottom, AppStyle.settingsBottomPadding)
        }
        .scrollDismissesKeyboard(.interactively)
        .tint(.primary)
        .atlasBackground()
        .atlasBackgroundTheme(.auth)
        .onAppear {
            if let remote = authStore.username, remote.isEmpty == false {
                input = remote
            } else if usernameStore.hasUsername {
                input = usernameStore.username
            }
        }
    }

    private var isValid: Bool {
        let normalized = normalizedInput()
        guard normalized.count >= 3 && normalized.count <= 20 else { return false }
        return normalized.range(of: "^[a-z0-9_]+$", options: .regularExpression) != nil
    }

    private func normalizedInput() -> String {
        input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    @MainActor
    private func save() async {
        guard isSaving == false else { return }
        guard isValid else {
            statusText = "Usernames are 3–20 chars: a–z, 0–9, underscore."
            return
        }
        isSaving = true
        statusText = nil
        let normalized = normalizedInput()
        let errorMessage = await authStore.setUsername(normalized)
        isSaving = false
        if let errorMessage {
            statusText = errorMessage
        } else {
            usernameStore.username = normalized
            usernameStore.dismissedPrompt = true
            statusText = "Saved!"
        }
    }
}

private struct AuthLandingView: View {
    @EnvironmentObject private var authStore: AuthStore
    @EnvironmentObject private var usernameStore: UsernameStore
    @State private var emailInput: String = ""
    @State private var passwordInput: String = ""
    @State private var status: Status?
    @State private var isWorking = false

    private enum Status {
        case info(String)
        case success(String)
        case error(String)

        var message: String {
            switch self {
            case .info(let text), .success(let text), .error(let text):
                return text
            }
        }

        var style: Color {
            switch self {
            case .info:
                return .secondary
            case .success:
                return .green.opacity(0.9)
            case .error:
                return .red
            }
        }
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Welcome")
                            .appFont(.brand)
                            .foregroundStyle(.primary)
                    Text("Sign in to continue")
                        .appFont(.title3, weight: .semibold)
                        .foregroundStyle(.primary)
                            .opacity(0.9)
                    }

                    VStack(spacing: 12) {
                        GlassInputRow(title: "Email", placeholder: "you@example.com", text: $emailInput, icon: "envelope.fill", isSecure: false, keyboard: .emailAddress)
                        GlassInputRow(title: "Password", placeholder: "••••••••", text: $passwordInput, icon: "lock.fill", isSecure: true, keyboard: .default, onSubmit: { Task { await signIn() } })
                    }

                    VStack(spacing: 12) {
                        Button {
                            Haptics.playLightTap()
                            Task { await signIn() }
                        } label: {
                            HStack {
                                if isWorking { ProgressView().tint(.primary) }
                                Text("Continue")
                            }
                            .frame(maxWidth: .infinity)
                            .padding()
                            .atlasGlassCard()
                        }
                        .disabled(isWorking || !isSignInValid)

                        Button {
                            Haptics.playLightTap()
                            Task { await signUp() }
                        } label: {
                            Text("Create Account")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .atlasGlassCard()
                                .opacity(0.9)
                        }
                        .disabled(isWorking || !isSignUpValid)
                    }

                    if let status {
                        Text(status.message)
                            .appFont(.body)
                            .foregroundStyle(status.style)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, AppStyle.screenHorizontalPadding)
                .padding(.top, AppStyle.screenTopPadding + AppStyle.headerTopPadding)
                .padding(.bottom, AppStyle.settingsBottomPadding)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .tint(.primary)
        .atlasBackground()
    }

    private var isSignInValid: Bool {
        emailInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
        passwordInput.isEmpty == false
    }

    private var isSignUpValid: Bool {
        emailInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false &&
        passwordInput.count >= 6
    }

    @MainActor
    private func signIn() async {
        guard isWorking == false else { return }
        isWorking = true
        status = nil
        defer { isWorking = false }

        #if DEBUG
        print("[AUTH][UI] signIn begin email=\(emailInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())")
        #endif
        let errorMessage = await authStore.signIn(email: emailInput, password: passwordInput)
        if let errorMessage {
            status = .error(errorMessage)
            #if DEBUG
            print("[AUTH][UI] signIn failed: \(errorMessage)")
            #endif
        } else {
            #if DEBUG
            print("[AUTH][UI] signIn ok user=\(authStore.userId ?? "nil")")
            #endif
        }
    }

    @MainActor
    private func signUp() async {
        guard isWorking == false else { return }
        isWorking = true
        status = nil
        defer { isWorking = false }

        let errorMessage = await authStore.signUp(email: emailInput, password: passwordInput)
        if let errorMessage {
            status = .error(errorMessage)
        } else {
            status = .success("Check your email and verify account, then sign in.")
            if authStore.username?.isEmpty == false, let name = authStore.username {
                usernameStore.username = name
            }
        }
    }

}

private struct GlassInputRow: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    let icon: String
    var isSecure: Bool = false
    var keyboard: UIKeyboardType = .default
    var onSubmit: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .appFont(.section, weight: .semibold)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if isSecure {
                        SecureField(placeholder, text: $text)
                            .textContentType(.password)
                            .submitLabel(.go)
                            .onSubmit { onSubmit?() }
                    } else {
                        TextField(placeholder, text: $text)
                            .textContentType(keyboard == .emailAddress ? .emailAddress : .username)
                            .submitLabel(.next)
                    }
                }
                .textInputAutocapitalization(.never)
                .keyboardType(keyboard)
                .autocorrectionDisabled(true)

                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(AppStyle.settingsGroupPadding)
            .atlasGlassCard()
        }
    }
}
