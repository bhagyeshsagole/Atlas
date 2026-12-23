import Foundation
import Supabase

/// The SDK owns tokens. The presentation layer only gets an identity while
/// that same session is still current, including after a suspended profile load.
struct Cloud {
    enum Registration: Equatable {
        case verifyEmail
        case authenticated(UUID)
        case invalidSession
    }

    static func registration(user: UUID, session: UUID?) -> Registration {
        guard let session else { return .verifyEmail }
        return session == user ? .authenticated(session) : .invalidSession
    }

    /// The server answered and turned this session down. A dropped, slow or
    /// unreadable response never counts, because the saved session may still be good.
    static func refused(_ error: any Error) -> Bool {
        switch error {
        case AuthError.sessionMissing:
            true
        case AuthError.api(_, let code, _, let response):
            [400, 401, 403, 404, 422].contains(response.statusCode) && code != .unexpectedFailure
        default:
            false
        }
    }

    /// Waits for the work or the limit, whichever ends first. The work keeps running.
    static func wait(for work: Task<Void, Never>, atMost limit: Duration) async {
        let (first, ending) = AsyncStream<Void>.makeStream()
        let done = Task { await work.value; ending.finish() }
        let clock = Task { try? await Task.sleep(for: limit); ending.finish() }
        defer { done.cancel(); clock.cancel() }
        for await _ in first {}
    }

    static func makeClient() -> SupabaseClient {
        let url = URL(string: Config.supabaseURL) ?? URL(string: "https://unconfigured.invalid")!
        var storage: any AuthLocalStorage = SecureSessionStorage()
        #if DEBUG && targetEnvironment(simulator)
        if Config.supabaseURL == "http://127.0.0.1:54321",
           ProcessInfo.processInfo.arguments.contains("--atlas-isolated-auth") {
            storage = SimulatorSessionStorage(
                survivesRelaunch: ProcessInfo.processInfo.arguments.contains("--atlas-persistent-auth")
            )
        }
        #endif
        return SupabaseClient(
            supabaseURL: url,
            supabaseKey: Config.supabaseAnonKey,
            options: .init(
                auth: .init(storage: storage, emitLocalSessionAsInitialSession: true),
                global: .init(session: SessionGuard.session())
            )
        )
    }

    static func identifier(_ user: UUID?) -> String {
        user?.atlasId ?? ""
    }

    private(set) var revision = UUID()

    mutating func invalidate() {
        revision = UUID()
    }

    func accepts(_ request: UUID, expected: UUID, current: UUID?) -> Bool {
        revision == request && expected == current && !Task.isCancelled
    }
}

#if DEBUG && targetEnvironment(simulator)
import os

/// Exercise the SDK on loopback without leaving an authenticated simulator.
/// The verifier can outlive a launch, so a reset link works after a cold start.
/// Launch tests also keep the session in a separate Keychain service. The next
/// isolated launch without that option deletes it.
private struct SimulatorSessionStorage: AuthLocalStorage {
    private let records = OSAllocatedUnfairLock(initialState: [String: Data]())
    private let secure = SecureSessionStorage()
    private let saved: SecureSessionStorage?

    init(survivesRelaunch: Bool) {
        let service = "atlas.qa.session"
        saved = survivesRelaunch ? SecureSessionStorage(service: service) : nil
        if !survivesRelaunch {
            SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        }
    }

    func store(key: String, value: Data) throws {
        if key.hasSuffix("-code-verifier") {
            try secure.store(key: "atlas.qa." + key, value: value)
        } else if let saved {
            try saved.store(key: key, value: value)
        } else {
            records.withLock { $0[key] = value }
        }
    }

    func retrieve(key: String) throws -> Data? {
        if key.hasSuffix("-code-verifier") {
            return try secure.retrieve(key: "atlas.qa." + key)
        }
        if let saved { return try saved.retrieve(key: key) }
        return records.withLock { $0[key] }
    }

    func remove(key: String) throws {
        if key.hasSuffix("-code-verifier") {
            try secure.remove(key: "atlas.qa." + key)
        } else if let saved {
            try saved.remove(key: key)
        } else {
            records.withLock { $0[key] = nil }
        }
    }
}
#endif
