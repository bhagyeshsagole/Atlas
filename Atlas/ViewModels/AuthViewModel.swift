import OSLog
import SwiftUI
import AuthenticationServices
import Supabase
import LocalAuthentication

// MARK: - Auth State

enum AuthState {
    case loading        // checking for existing session on launch
    case unauthenticated
    case authenticated(User)
}

// MARK: - AuthViewModel

@MainActor
@Observable
final class AuthViewModel {

    var authState: AuthState = .loading
    var isLoading: Bool = false
    var errorMessage: String? = nil
    /// True once the user has completed (or skipped) the health-permission onboarding step.
    /// Returning users have this set immediately on session restore.
    var onboardingComplete: Bool = false

    var isDeletingAccount: Bool = false
    var deleteAccountError: String? = nil
    var isPasswordRecoveryPresented = false
    private(set) var recoveryOwner: UUID?
    var passwordResetMessage: String? = nil

    /// This device has a saved session that the server has not confirmed.
    private(set) var sessionUnreachable = false
    /// The server ended the last session, so the athlete did not choose to sign out.
    private(set) var sessionRefused = false

    var entry: EntryPolicy {
        switch authState {
        case .loading:
            EntryPolicy(restoring: true, account: nil, onboarded: false)
        case .unauthenticated:
            EntryPolicy(restoring: sessionUnreachable, account: nil, onboarded: false, reachable: !sessionUnreachable)
        case .authenticated(let user):
            EntryPolicy(restoring: false, account: user.id, onboarded: onboardingComplete)
        }
    }

    var isAuthenticated: Bool {
        if case .authenticated = authState { return true }
        return false
    }

    var currentUserId: String {
        SupabaseService.shared.currentUserId
    }

    private let supabase: SupabaseClient

    private var cloud = Cloud()
    private var eventListener: Task<Void, Never>?
    /// The athlete signed this account out here. A refresh that was already in
    /// flight can still save a new session, so remove it when it arrives.
    private var departed: UUID?

    private var apple = AppleAttempt()
    private let recovery = RecoveryRequest()

    // MARK: - Init

    private let accountChanged: @MainActor (AccountChange) -> Void

    init(client: SupabaseClient = SupabaseService.shared.client,
         accountChanged: @escaping @MainActor (AccountChange) -> Void = AccountChange.updateSessions) {
        supabase = client
        self.accountChanged = accountChanged
        Task { await restoreSession() }
        eventListener = Task { [weak self] in
            for await (event, session) in client.auth.authStateChanges {
                guard let self else { return }
                if event == .passwordRecovery, let session {
                    self.presentRecovery(for: session.user.id)
                }
                if (event == .signedOut || event == .userDeleted), client.auth.currentSession == nil,
                   self.entry != .welcome {
                    self.endSession(refused: self.departed == nil)
                }
                if event == .tokenRefreshed, let session {
                    Task { await self.sessionRefreshed(for: session.user.id) }
                }
            }
        }
    }

    isolated deinit { eventListener?.cancel() }

    private func endSession(refused: Bool = false) {
        cloud.invalidate()
        accountChanged(.closed)
        ProfileService.shared.forget()
        sessionUnreachable = false
        sessionRefused = refused
        onboardingComplete = false
        apple.cancel()
        recoveryOwner = nil
        isPasswordRecoveryPresented = false
        passwordResetMessage = nil
        errorMessage = nil
        authState = .unauthenticated
    }

    private func sessionRefreshed(for account: UUID) async {
        if account == departed {
            // A sign-in under way decides which account stays on this device.
            while isLoading { try? await Task.sleep(for: .milliseconds(200)) }
            guard let departed, supabase.auth.currentUser?.id == departed, entry == .welcome else { return }
            try? await supabase.auth.signOut(scope: .local)
        } else if sessionUnreachable, !isLoading {
            await restoreSession()
        }
    }

    // MARK: - Session Restore

    func restoreSession() async {
        guard recoveryOwner == nil else { return }
        cloud.invalidate()
        let request = cloud.revision
        let saved = supabase.auth.currentUser?.id
        if sessionUnreachable {
            authState = .loading
            sessionUnreachable = false
        }
        do {
            let session = try await supabase.auth.session
            await activate(session.user, request: request, returning: true)
        } catch {
            guard request == cloud.revision else { return }
            // After a restart, the Keychain can't be read until the passcode is entered once.
            let locked = saved == nil && !UIApplication.shared.isProtectedDataAvailable
            if !locked, saved == nil || Cloud.refused(error) {
                endSession(refused: saved != nil)
            } else {
                // Keep the saved session. The next refresh or retry can still confirm it.
                sessionUnreachable = true
                authState = .unauthenticated
            }
        }
    }

    private func activate(_ user: User, request: UUID, returning: Bool = false, name: String? = nil) async {
        func isCurrent() -> Bool {
            cloud.accepts(request, expected: user.id, current: supabase.auth.currentSession?.user.id)
        }

        guard isCurrent() else { return }
        logAuthUser(user)
        let record = Task {
            await upsertUserRecord(for: user, displayName: name)
            guard isCurrent() else { return }
            await ProfileService.shared.load(userId: user.id)
        }
        if returning {
            // Units are already saved on this device. A slow profile must not hold the launch.
            await Cloud.wait(for: record, atMost: .seconds(3))
        } else {
            await record.value
        }
        guard isCurrent() else { return }
        // A completed sign-in supersedes any earlier reset request.
        try? recovery.clear()
        departed = nil
        sessionUnreachable = false
        sessionRefused = false
        onboardingComplete = returning
        accountChanged(.opened(user.id, returning: returning))
        authState = .authenticated(user)
        scheduleSpotlightReindex(userId: user.id, force: !returning)
    }

    // MARK: - Apple Sign-In

    func handleAppleSignInRequest(_ request: ASAuthorizationAppleIDRequest) {
        errorMessage = nil
        passwordResetMessage = nil
        apple.prepare(request)
    }

    func handleAppleSignInResult(_ result: Result<ASAuthorization, Error>) async {
        guard !isLoading, !isAuthenticated else {
            apple.cancel()
            return
        }
        switch result {
        case .failure(let error):
            apple.cancel()
            errorMessage = AppleAttempt.failureMessage(error)
        case .success(let authorization):
            let credential = authorization.credential as? ASAuthorizationAppleIDCredential
            guard let exchange = apple.consume(state: credential?.state, token: credential?.identityToken,
                                               name: credential?.fullName) else {
                errorMessage = String(localized: "Atlas couldn’t verify your Apple Account. Sign in again.")
                return
            }
            let request = cloud.revision
            isLoading = true
            defer { isLoading = false }
            do {
                let session = try await supabase.auth.signInWithIdToken(
                    credentials: .init(provider: .apple, idToken: exchange.token, nonce: exchange.nonce)
                )
                await activate(session.user, request: request, name: exchange.displayName)
            } catch {
                if request == cloud.revision {
                    errorMessage = String(localized: "Atlas couldn’t sign you in. Check your connection and try again.")
                }
            }
        }
    }

    // MARK: - Email Authentication

    func signUpWithEmail(email: String, password: String) async {
        let request = cloud.revision
        await runEmailAuth {
            // Signup replaces the same SDK verifier used by password reset.
            try recovery.clear()
            let response = try await supabase.auth.signUp(email: email, password: password)
            guard request == cloud.revision else { return }
            switch Cloud.registration(user: response.user.id, session: response.session?.user.id) {
            case .authenticated:
                await activate(response.user, request: request)
            case .verifyEmail:
                passwordResetMessage = String(localized: "Check your email to confirm your account, then sign in.")
            case .invalidSession:
                errorMessage = String(localized: "We couldn’t verify this account. Please sign in again.")
            }
        }
    }

    func signInWithEmail(email: String, password: String) async {
        let request = cloud.revision
        await runEmailAuth {
            let session = try await supabase.auth.signIn(email: email, password: password)
            await activate(session.user, request: request)
        }
    }

    func sendPasswordReset(email: String) async {
        await runEmailAuth {
            try recovery.remember(email: email)
            do {
                try await supabase.auth.resetPasswordForEmail(
                    email, redirectTo: URL(string: Config.supabaseRedirectURL)
                )
            } catch {
                try? recovery.clear()
                throw error
            }
            passwordResetMessage = String(localized: "If you have an Atlas account, check your email for a reset link.")
        }
    }

    private func presentRecovery(for account: UUID) {
        guard account == supabase.auth.currentSession?.user.id else { return }
        // Invalidate any profile load before the signed-in tree starts background work.
        cloud.invalidate()
        authState = .loading
        sessionUnreachable = false
        recoveryOwner = account
        errorMessage = nil
        passwordResetMessage = nil
        isPasswordRecoveryPresented = true
    }

    func updateRecoveredPassword(_ password: String) async {
        guard password.count >= 6, isPasswordRecoveryPresented, let owner = recoveryOwner,
              owner == supabase.auth.currentSession?.user.id else {
            errorMessage = String(localized: "This reset link is no longer valid. Request a new one.")
            return
        }
        let request = cloud.revision
        await runEmailAuth {
            let updated = try await supabase.auth.update(user: UserAttributes(password: password))
            guard updated.id == owner, recoveryOwner == owner,
                  cloud.accepts(request, expected: owner, current: supabase.auth.currentSession?.user.id)
            else { return }
            passwordResetMessage = String(localized: "Your password was updated.")
            isPasswordRecoveryPresented = false
        }
    }

    func recoveryDismissed() {
        guard !isPasswordRecoveryPresented, let owner = recoveryOwner else { return }
        recoveryOwner = nil
        errorMessage = nil
        guard owner == supabase.auth.currentSession?.user.id else {
            endSession()
            return
        }
        Task { await restoreSession() }
    }

    private func runEmailAuth(_ operation: () async throws -> Void) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        passwordResetMessage = nil
        defer { isLoading = false }
        do { try await operation() }
        catch {
            let code = (error as? AuthError)?.errorCode
            let message = error.localizedDescription.lowercased()
            if code == .emailExists || code == .userAlreadyExists || message.contains("already registered") || message.contains("already been registered") {
                errorMessage = String(localized: "This email already has an Atlas account. Sign in with Apple or select Send reset link.")
            } else if code == .invalidCredentials || message.contains("invalid login") || message.contains("invalid credentials") {
                errorMessage = String(localized: "That email or password is incorrect.")
            } else if message.contains("password") && message.contains("6") {
                errorMessage = String(localized: "Use a password with at least 6 characters.")
            } else if code == .weakPassword {
                errorMessage = String(localized: "Choose a stronger password and try again.")
            } else if code == .overRequestRateLimit || code == .overEmailSendRateLimit || message.contains("rate limit") || message.contains("too many") {
                errorMessage = String(localized: "Too many attempts. Wait a few minutes before trying again.")
            } else if code == .emailNotConfirmed || message.contains("not confirmed") {
                errorMessage = String(localized: "Confirm your email before you sign in.")
            } else if message.contains("email") && message.contains("invalid") {
                errorMessage = String(localized: "Check your email address and try again.")
            } else if error is URLError || message.contains("connect") || message.contains("offline") {
                errorMessage = String(localized: "Atlas couldn’t connect. Check your connection and try again.")
            } else {
                errorMessage = String(localized: "Atlas couldn’t complete the request. Please try again.")
            }
        }
    }

    // MARK: - Sign Out

    func signOut() async {
        let account = supabase.auth.currentUser?.id
        departed = account
        // Clear this device first. The server call can fail or outlast the app.
        await AtlasSpotlightIndexer.shared.deleteAll(userId: account)
        MilestoneTracker.shared.resetAll()
        ErrorMonitoring.reset()
        await Cloud.wait(for: Task { await NotificationService.shared.releasePushToken() }, atMost: .seconds(3))
        // The SDK removes the saved session before it contacts the server, so an
        // error here means the other devices on this account stay signed in.
        do { try await supabase.auth.signOut() }
        catch { AppLogger.auth.error("[Auth] Sign-out did not reach the server: \(error)") }
        guard supabase.auth.currentSession == nil else { return }
        if entry != .welcome { endSession() }
    }

    // MARK: - Delete Account

    /// Face ID / Touch ID / passcode gate before the destructive account-delete
    /// call — proves whoever is holding the unlocked device right now is
    /// authorized, without the UX oddity of re-running Sign in with Apple
    /// while already signed in.
    func reauthenticateWithBiometrics() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No biometrics/passcode set up on this device — nothing to gate with.
            return true
        }
        do {
            return try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: "Confirm it's you before deleting your account"
            )
        } catch {
            return false
        }
    }

    /// Permanently deletes the signed-in user's account via the `delete-account`
    /// edge function (service-role delete of the auth.users row — everything
    /// else cascades). Call only after `reauthenticateWithBiometrics()` succeeds.
    func deleteAccount() async {
        isDeletingAccount = true
        deleteAccountError = nil
        defer { isDeletingAccount = false }

        guard let endpointURL = URL(string: "\(Config.supabaseURL)/functions/v1/delete-account") else {
            deleteAccountError = "Invalid server configuration."
            return
        }

        do {
            let deletedUserId = UUID(uuidString: SupabaseService.shared.currentUserId)
            let accessToken = try await supabase.auth.session.accessToken

            var request = URLRequest(url: endpointURL)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(Config.supabaseAnonKey, forHTTPHeaderField: "apikey")
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
                deleteAccountError = "Account deletion failed. Please try again."
                AppLogger.auth.error("[Auth] deleteAccount failed: \(String(data: data, encoding: .utf8) ?? "")")
                return
            }

            await AtlasSpotlightIndexer.shared.deleteAll(userId: deletedUserId)
            departed = deletedUserId
            try? await supabase.auth.signOut()
            MilestoneTracker.shared.resetAll()
            ErrorMonitoring.reset()
            endSession()
            if let deletedUserId { accountChanged(.deleted(deletedUserId)) }
        } catch {
            deleteAccountError = "Account deletion failed. Please try again."
            AppLogger.auth.error("[Auth] deleteAccount error: \(error)")
        }
    }

    // MARK: - Handle Auth Redirect (deep link)

    func handleAuthRedirect(_ url: URL) {
        Task {
            do {
                let session = try await supabase.auth.session(from: url)
                guard session.user.id == supabase.auth.currentSession?.user.id else { return }
                if (try? recovery.consumeAfterExchange(callback: url, verifiedEmail: session.user.email)) == true {
                    presentRecovery(for: session.user.id)
                    return
                }
                await restoreSession()
            } catch {
                guard url.scheme == "atlas", url.host == "auth-callback" else { return }
                errorMessage = String(localized: "Atlas couldn’t verify this link. Request a new one and open it on this device.")
            }
        }
    }

    // MARK: - Upsert User Record

    private func upsertUserRecord(for user: User, displayName: String? = nil) async {
        struct UserUpsert: Encodable {
            let id: String
            let display_name: String
            let updated_at: Date
        }

        let userId = user.id.atlasId
        let name = displayName
            ?? user.userMetadata["full_name"]?.stringValue
            ?? user.email
            ?? ""

        AppLogger.auth.debug("[Auth] Saving user_id to users table: \(userId, privacy: .private(mask: .hash))")

        let payload = UserUpsert(
            id: userId,
            display_name: name,
            updated_at: Date()
        )

        do {
            try await supabase
                .from("users")
                // On later sign-ins Apple omits the name. Keep the name the athlete saved.
                .upsert(payload, onConflict: "id", returning: .minimal, ignoreDuplicates: displayName == nil)
                .execute()
        } catch {
            // Non-fatal — user row may already exist
            AppLogger.auth.error("[Auth] upsertUserRecord failed: \(error)")
        }
    }

    private func scheduleSpotlightReindex(userId: UUID, force: Bool) {
        Task {
            if force {
                await AtlasSpotlightIndexer.shared.reindexAll(userId: userId)
            } else {
                await AtlasSpotlightIndexer.shared.reindexAfterLaunchIfNeeded(userId: userId)
            }
        }
    }

    private func logAuthUser(_ user: User) {
        AppLogger.auth.debug("[Auth] Supabase auth.uid = \(user.id, privacy: .private(mask: .hash))")
        AppLogger.auth.debug("[Auth] Supabase auth.uid string = \(user.id.uuidString, privacy: .private(mask: .hash))")
        AppLogger.auth.debug("[Auth] Lowercased = \(user.id.atlasId, privacy: .private(mask: .hash))")
    }
}
