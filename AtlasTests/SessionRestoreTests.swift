import Foundation
import Security
import Supabase
import Testing
@testable import Atlas

/// Restores real Keychain records through the pinned SDK. The server is an
/// in-process stub, so no request leaves the test host.
@MainActor
@Suite("F-016…018 session restoration", .serialized)
struct SessionRestoreTests {
    @Test("A sign-in asks for the first-run steps once, then a relaunch opens the same account")
    func relaunch() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        device.server.on("/token") { _ in .session(device.session(account)) }

        let first = device.launch()
        try await first.settles(on: .welcome)
        await first.signInWithEmail(email: "entry@atlas.invalid", password: "654321")
        #expect(first.entry == .permissions(account))
        #expect(!first.entry.permits(account))
        #expect(try device.savedToken() != nil)

        let second = device.launch()
        #expect(second.entry == .restoring)
        try await second.settles(on: .signedIn(account))
        #expect(second.onboardingComplete)
    }

    @Test("An expired session stays closed until the refresh succeeds")
    func expired() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        try device.save(device.session(account, token: "old", expired: true))
        let hold = Hold()
        device.server.on("/token") { _ in
            await hold.wait()
            return .session(device.session(account, token: "new"))
        }

        let model = device.launch()
        try await Task.sleep(for: .milliseconds(600))
        #expect(model.entry == .restoring)
        #expect(!model.isAuthenticated)
        await hold.open()
        try await model.settles(on: .signedIn(account))
        #expect(try device.savedToken() == "new")
    }

    @Test("A session the server ended opens the welcome screen and stays there")
    func refused() async throws {
        let device = Device()
        defer { device.erase() }
        try device.save(device.session(UUID(), expired: true))
        device.server.on("/token") { _ in
            .json(400, #"{"error_code":"refresh_token_not_found","msg":"Invalid Refresh Token"}"#)
        }

        let model = device.launch()
        try await model.settles(on: .welcome)
        #expect(model.sessionRefused)
        #expect(try device.savedToken() == nil)
        let next = device.launch()
        try await next.settles(on: .welcome)
        #expect(!next.sessionRefused)
    }

    @Test("Without a connection the saved session survives and a retry opens it",
          arguments: [Reply.failure(.notConnectedToInternet), .json(503, "Unavailable"), .json(403, "<html>")])
    func offline(reply: Reply) async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        try device.save(device.session(account, token: "old", expired: true))
        device.server.on("/token") { _ in reply }

        let model = device.launch()
        try await model.settles(on: .unreachable)
        #expect(!model.isAuthenticated)
        #expect(!model.entry.permits(account))
        #expect(!model.sessionRefused)
        #expect(try device.savedToken() == "old")

        device.server.on("/token") { _ in .session(device.session(account, token: "new")) }
        await model.restoreSession()
        #expect(model.entry == .signedIn(account))
        #expect(!model.sessionUnreachable)
    }

    @Test("A later background refresh opens the account without another tap")
    func reconnect() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        try device.save(device.session(account, expired: true))
        device.server.on("/token") { _ in .failure(.notConnectedToInternet) }
        let client = device.client()
        let model = AuthViewModel(client: client, accountChanged: { _ in })
        try await model.settles(on: .unreachable)

        device.server.on("/token") { _ in .session(device.session(account)) }
        _ = try await client.auth.refreshSession()
        try await model.settles(on: .signedIn(account))
    }

    @Test("Signing out during a refresh discards the session that arrives afterwards")
    func signOutDuringRefresh() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        try device.save(device.session(account, token: "old", expired: true))
        let hold = Hold()
        device.server.on("/token") { _ in
            await hold.wait()
            return .session(device.session(account, token: "late"))
        }

        let model = device.launch()
        try await hold.reached()
        #expect(model.entry == .restoring)
        await model.signOut()
        #expect(model.entry == .welcome)
        #expect(!model.sessionRefused)
        await hold.open()
        try await Task.sleep(for: .seconds(1))
        #expect(model.entry == .welcome)
        #expect(try device.savedToken() == nil)

        let next = device.launch()
        try await next.settles(on: .welcome)
    }

    @Test("Signing out offline still closes the account on this device")
    func signOutOffline() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        try device.save(device.session(account))
        let model = device.launch()
        try await model.settles(on: .signedIn(account))

        device.server.on("/logout") { _ in .failure(.notConnectedToInternet) }
        await model.signOut()
        #expect(model.entry == .welcome)
        #expect(!model.onboardingComplete)
        #expect(ProfileService.shared.profile == nil)
        #expect(try device.savedToken() == nil)
    }

    @Test("Saved sessions open before the first signed-in screen and close on sign-out")
    func accountChanges() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        device.server.on("/token") { _ in .session(device.session(account)) }
        var changes: [AccountChange] = []
        var entries: [EntryPolicy] = []
        var model: AuthViewModel?
        let record: @MainActor (AccountChange) -> Void = { change in
            changes.append(change)
            if let model { entries.append(model.entry) }
        }
        model = device.launch(record)
        try await model?.settles(on: .welcome)
        #expect(changes == [.closed])
        await model?.signInWithEmail(email: "entry@atlas.invalid", password: "654321")
        #expect(changes.last == .opened(account, returning: false))
        #expect(entries.last?.permits(account) == false)

        changes = []
        model = nil
        model = device.launch(record)
        try await model?.settles(on: .signedIn(account))
        #expect(changes == [.opened(account, returning: true)])
        #expect(entries.last == .restoring)
        await model?.signOut()
        #expect(changes.last == .closed)
    }

    @Test("A profile that never loads can't hold a returning account on the launch screen")
    func slowProfile() async throws {
        let device = Device()
        defer { device.erase() }
        let account = UUID()
        try device.save(device.session(account))
        let hold = Hold()
        device.server.on("/users") { _ in
            await hold.wait()
            return .json(201, "")
        }

        let model = device.launch()
        try await hold.reached()
        #expect(model.entry == .restoring)
        try await model.settles(on: .signedIn(account), within: .seconds(6))
        await hold.open()
    }
}

// MARK: - Fixture

private struct Timeout: Error { let entry: EntryPolicy }

private extension AuthViewModel {
    func settles(on expected: EntryPolicy, within limit: Duration = .seconds(10)) async throws {
        let deadline = ContinuousClock.now + limit
        while entry != expected {
            guard ContinuousClock.now < deadline else { throw Timeout(entry: entry) }
            // A saved account must never open on the way to a different result.
            if case .signedIn = entry { throw Timeout(entry: entry) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

/// One Keychain service stands in for one device. Each launch builds a new client.
private final class Device: Sendable {
    let server = StubServer()
    private let key = "session"
    private let service = "atlas.test." + UUID().uuidString
    private var storage: SecureSessionStorage { SecureSessionStorage(service: service) }

    func client() -> SupabaseClient {
        let storage = storage, key = key, id = server.id
        return StubServer.build {
            SupabaseClient(
                supabaseURL: URL(string: "http://atlas.invalid")!,
                supabaseKey: "local-simulator-only",
                options: .init(
                    auth: .init(storage: storage, storageKey: key, autoRefreshToken: false,
                                emitLocalSessionAsInitialSession: true),
                    global: .init(headers: [StubServer.header: id], session: StubServer.urlSession)
                )
            )
        }
    }

    @MainActor func launch(_ accountChanged: @escaping @MainActor (AccountChange) -> Void = { _ in }) -> AuthViewModel {
        AuthViewModel(client: client(), accountChanged: accountChanged)
    }

    func session(_ account: UUID, token: String = "refresh", expired: Bool = false) -> Session {
        let life: TimeInterval = expired ? -60 : 3600
        let user = User(id: account, appMetadata: [:], userMetadata: [:], aud: "authenticated",
                        createdAt: .init(timeIntervalSince1970: 0), updatedAt: .init(timeIntervalSince1970: 0))
        return Session(accessToken: "access-" + token, tokenType: "bearer", expiresIn: life,
                       expiresAt: Date().timeIntervalSince1970 + life, refreshToken: token, user: user)
    }

    func save(_ session: Session) throws {
        try storage.store(key: key, value: JSONEncoder().encode(session))
    }

    func savedToken() throws -> String? {
        try storage.retrieve(key: key).map { try JSONDecoder().decode(Session.self, from: $0).refreshToken }
    }

    func erase() {
        server.close()
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
    }
}
