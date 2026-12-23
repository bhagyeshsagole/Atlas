import SwiftUI
import AuthenticationServices

// MARK: - Onboarding Step

private enum OnboardingStep {
    case signIn
    case healthPermission
    case notificationPermission
}

// MARK: - OnboardingView

struct OnboardingView: View {

    @Environment(AuthViewModel.self) private var auth
    @State private var step: OnboardingStep = .signIn
    @State private var showEmailForm = false
    @State private var creatingAccount = false
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            switch step {
            case .signIn:
                signInContent
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: .move(edge: .leading).combined(with: .opacity)
                    ))

            case .healthPermission:
                HealthPermissionView(
                    onAllow: { step = .notificationPermission },
                    onSkip:  { step = .notificationPermission }
                )
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .leading).combined(with: .opacity)
                ))

            case .notificationPermission:
                NotificationPermissionView(
                    onAllow: {
                        Task {
                            await NotificationService.shared.requestPermissionIfNeeded()
                            finishOnboarding()
                        }
                    },
                    onSkip: { finishOnboarding() }
                )
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .opacity
                ))
            }
        }
        .animation(.smooth(duration: 0.4), value: step)
        .onAppear {
            continueAfterAuthenticationIfNeeded()
        }
        .onChange(of: auth.isAuthenticated) { _, isAuthenticated in
            guard isAuthenticated else { return }
            continueAfterAuthenticationIfNeeded()
        }
        .overlay {
            if auth.isLoading {
                Color.black.opacity(0.35).ignoresSafeArea()
                ProgressView().tint(Theme.accent)
            }
        }
    }

    // MARK: - Sign-In Screen

    private var signInContent: some View {
        VStack(spacing: 0) {
            Spacer()

            VStack(spacing: 0) {
                Text("Atlas")
                    .font(.system(size: 74, weight: .bold, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                    .tracking(-0.6)
            }

            Spacer()

            VStack(spacing: Theme.Spacing.sm) {
                SignInWithAppleButton(.signIn) { request in
                    auth.handleAppleSignInRequest(request)
                } onCompletion: { result in
                    Task { await auth.handleAppleSignInResult(result) }
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 52)
                .cornerRadius(Theme.Radius.pill)

                if showEmailForm {
                    VStack(spacing: 10) {
                        TextField("Email", text: $email)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        SecureField("Password", text: $password)
                            .textContentType(creatingAccount ? .newPassword : .password)
                            .padding(14)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                        Button(creatingAccount ? "Create Account" : "Sign In") {
                            Task {
                                if creatingAccount { await auth.signUpWithEmail(email: email, password: password) }
                                else { await auth.signInWithEmail(email: email, password: password) }
                            }
                        }
                        .font(Theme.Font.headline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(.white, in: Capsule())
                        .disabled(email.isEmpty || password.count < 6)
                        .opacity(email.isEmpty || password.count < 6 ? 0.5 : 1)

                        HStack {
                            Button(creatingAccount ? "Have an account? Sign In" : "Create Account") {
                                creatingAccount.toggle(); auth.errorMessage = nil
                            }
                            Spacer()
                            Button("Forgot password?") {
                                Task { await auth.sendPasswordReset(email: email) }
                            }
                            .disabled(email.isEmpty)
                        }
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    Button("Continue with Email") {
                        withAnimation(.smooth) { showEmailForm = true }
                    }
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .overlay(Capsule().stroke(.white.opacity(0.35)))
                }

                if let error = auth.errorMessage {
                    Text(error)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                        .multilineTextAlignment(.center)
                }
                if let message = auth.passwordResetMessage {
                    Text(message).font(Theme.Font.caption).foregroundStyle(Theme.readinessGreen)
                }
            }
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.bottom, Theme.Spacing.xxl)
        }
    }

    // MARK: - Finish

    private func finishOnboarding() {
        auth.onboardingComplete = true
    }

    private func continueAfterAuthenticationIfNeeded() {
        guard auth.isAuthenticated, step == .signIn else { return }

        // Small delay so the sign-in transition feels deliberate.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard auth.isAuthenticated, step == .signIn else { return }
            if HealthKitService.shared.isAvailable {
                step = .healthPermission
            } else {
                // No HealthKit support: complete onboarding and enter the app.
                finishOnboarding()
            }
        }
    }
}

#Preview {
    OnboardingView()
        .environment(AuthViewModel())
}
