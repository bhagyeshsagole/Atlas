import AuthenticationServices
import CryptoKit
import SwiftUI

struct AppleSignIn: View {
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        SignInWithAppleButton(.signIn) { request in
            auth.handleAppleSignInRequest(request)
        } onCompletion: { result in
            Task { await auth.handleAppleSignInResult(result) }
        }
        .signInWithAppleButtonStyle(appearance == .light ? .black : .white)
        // The native control keeps its creation style on a system appearance change.
        .id(appearance)
        .frame(height: AtlasDesign.Layout.control)
        .clipShape(Capsule())
        .accessibilityIdentifier("entry.apple")
    }
}

/// One request owns one nonce. Only its digest goes to Apple.
struct AppleAttempt {
    struct Exchange {
        let token: String
        let nonce: String
        let displayName: String?
    }

    private struct Challenge {
        let state = UUID().uuidString
        let nonce = SymmetricKey(size: .bits256).withUnsafeBytes { bytes in
            bytes.map { String(format: "%02x", $0) }.joined()
        }
    }
    private var pending: Challenge?

    @MainActor
    mutating func prepare(_ request: ASAuthorizationAppleIDRequest) {
        let challenge = Challenge()
        pending = challenge
        request.requestedScopes = [.fullName, .email]
        request.state = challenge.state
        request.nonce = SHA256.hash(data: Data(challenge.nonce.utf8))
            .map { String(format: "%02x", $0) }.joined()
    }

    mutating func cancel() {
        pending = nil
    }

    mutating func consume(state: String?, token: Data?, name: PersonNameComponents?) -> Exchange? {
        defer { pending = nil }
        guard let pending, state == pending.state, let token,
              let idToken = String(data: token, encoding: .utf8), !idToken.isEmpty else { return nil }
        let parts = [name?.givenName, name?.familyName]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return Exchange(token: idToken, nonce: pending.nonce,
                        displayName: parts.isEmpty ? nil : parts.joined(separator: " "))
    }

    static func failureMessage(_ error: Error) -> String? {
        if (error as? ASAuthorizationError)?.code == .canceled { return nil }
        #if targetEnvironment(simulator)
        if (error as? ASAuthorizationError)?.code == .unknown {
            return String(localized: "Sign in with Apple needs an Apple Account in Simulator. You can also sign in with email.")
        }
        #endif
        return String(localized: "Sign in with Apple couldn’t finish. Try again or use email.")
    }
}
