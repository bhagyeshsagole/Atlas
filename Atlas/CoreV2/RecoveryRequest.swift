import CryptoKit
import Foundation

/// Records why this installation requested a PKCE code. This is presentation
/// state only. The SDK still has to exchange the code and verify the account.
struct RecoveryRequest {
    private let storage = SecureSessionStorage()
    private let key: String

    init(endpoint: String = Config.supabaseURL) {
        key = "atlas.password-reset." + endpoint
    }

    func remember(email: String) throws {
        guard let fingerprint = fingerprint(email) else {
            throw RequestError.missingAddress
        }
        try storage.store(key: key, value: fingerprint)
    }

    func clear() throws {
        try storage.remove(key: key)
    }

    /// A successful SDK exchange consumes the PKCE verifier even if the
    /// resulting account differs from the one that requested the email.
    func consumeAfterExchange(callback: URL, verifiedEmail: String?) throws -> Bool {
        guard let stored = try storage.retrieve(key: key) else { return false }
        try clear()
        guard let endpoint = URL(string: Config.supabaseRedirectURL),
              callback.scheme?.lowercased() == endpoint.scheme,
              callback.host?.lowercased() == endpoint.host,
              callback.port == nil, callback.user == nil, callback.password == nil,
              callback.path.isEmpty || callback.path == "/",
              let query = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              !query.contains(where: { ["error", "error_code", "error_description"].contains($0.name) })
        else { return false }
        let codes = query.filter { $0.name == "code" }
        guard codes.count == 1, codes.first?.value?.isEmpty == false,
              let verifiedEmail, let account = fingerprint(verifiedEmail) else { return false }
        return account == stored
    }

    private func fingerprint(_ address: String) -> Data? {
        let normalized = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return nil }
        return Data(SHA256.hash(data: Data(normalized.utf8)))
    }

    private enum RequestError: Error { case missingAddress }
}
