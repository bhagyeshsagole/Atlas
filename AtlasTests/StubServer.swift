import Foundation
import os
import Supabase
import Testing
@testable import Atlas

/// Answers requests inside the test process, so nothing reaches a network.
/// Each instance sees only the requests that carry its own header.
final class StubServer: Sendable {
    struct Call: Sendable {
        let method: String
        let path: String
        let query: [String: String]
        let body: Data

        var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
        /// The rows of a write that sends several at once.
        var rows: [[String: Any]] { (try? JSONSerialization.jsonObject(with: body)) as? [[String: Any]] ?? [] }
    }

    typealias Handler = @Sendable (Call) async -> Reply
    static let header = "X-Atlas-Test"
    static let urlSession = session([])

    /// The first protocol that accepts a request answers it.
    static func session(_ first: [AnyClass]) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = first + [StubWire.self]
        return URLSession(configuration: configuration)
    }

    private static let building = OSAllocatedUnfairLock()

    /// The SDK numbers its clients without a lock. Two that start together can share a session, so tests create one at a time.
    static func build(_ make: @Sendable () -> SupabaseClient) -> SupabaseClient { building.withLock(make) }

    private struct State {
        var handlers: [String: Handler] = [:]
        var calls: [Call] = []
    }
    private static let servers = OSAllocatedUnfairLock(initialState: [String: State]())

    let id = UUID().uuidString

    /// The longest matching path suffix answers. A path without a handler gets an empty object.
    func on(_ suffix: String, _ handler: @escaping Handler) {
        Self.servers.withLock { $0[id, default: .init()].handlers[suffix] = handler }
    }

    func calls(to suffix: String) -> [Call] {
        Self.servers.withLock { $0[id]?.calls.filter { $0.path.hasSuffix(suffix) } ?? [] }
    }

    func close() {
        signIn(nil)
        Self.servers.withLock { $0[id] = nil }
    }

    private var storage: SecureSessionStorage { .init(service: "atlas.test." + id) }

    /// Saves a session for the account, or removes it. The next request from `client()` uses it.
    func signIn(_ account: UUID?, expired: Bool = false) {
        let key = "sb-atlas-auth-token"
        guard let account else { return try! storage.remove(key: key) }
        let user = User(id: account, appMetadata: [:], userMetadata: [:], aud: "authenticated",
                        createdAt: .init(timeIntervalSince1970: 0), updatedAt: .init(timeIntervalSince1970: 0))
        let session = Session(accessToken: "a.b.c", tokenType: "bearer", expiresIn: 3600,
                              expiresAt: Date().timeIntervalSince1970 + (expired ? -60 : 3600), refreshToken: "refresh", user: user)
        try! storage.store(key: key, value: JSONEncoder().encode(session))
    }

    /// A client without a session, for services that take the client as a dependency.
    func client(session: URLSession = urlSession) -> SupabaseClient {
        let storage = storage, id = id
        return Self.build {
            SupabaseClient(
                supabaseURL: URL(string: "http://atlas.invalid")!,
                supabaseKey: "local-simulator-only",
                options: .init(
                    auth: .init(storage: storage, autoRefreshToken: false,
                                emitLocalSessionAsInitialSession: true),
                    global: .init(headers: [Self.header: id], session: session)
                )
            )
        }
    }

    fileprivate static func reply(to request: URLRequest) async -> Reply {
        // A request outside the Supabase client has no header, so its path starts with the ID.
        let id = request.value(forHTTPHeaderField: header) ?? request.url?.pathComponents.dropFirst().first ?? ""
        let parts = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        let call = Call(
            method: request.httpMethod ?? "GET", path: parts?.path ?? "",
            query: Dictionary((parts?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $0 + "," + $1 }),
            body: request.httpBody ?? request.httpBodyStream.map(read) ?? Data()
        )
        let handler: Handler? = servers.withLock { servers in
            guard servers[id] != nil else { return nil }
            servers[id]?.calls.append(call)
            return servers[id]?.handlers.filter { call.path.hasSuffix($0.key) }.max { $0.key.count < $1.key.count }?.value
        }
        return await handler?(call) ?? .json(200, "{}")
    }

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
            data.append(buffer, count: count)
        }
        return data
    }
}

enum Reply: Sendable, CustomTestStringConvertible {
    case json(Int, String)
    /// PostgREST adds the total to a page when the request asks for it.
    case counted(Int, String, total: Int)
    case failure(URLError.Code)

    static func session(_ session: Session) -> Reply {
        let data = try? AuthClient.Configuration.jsonEncoder.encode(session)
        return .json(200, String(decoding: data ?? Data(), as: UTF8.self))
    }

    var testDescription: String {
        switch self {
        case .json(let status, _), .counted(let status, _, _): "HTTP \(status)"
        case .failure(let code): "URLError \(code.rawValue)"
        }
    }
}

/// Holds a reply until the test opens it.
actor Hold {
    private var opened = false
    private var arrivals = 0

    func wait() async {
        arrivals += 1
        while !opened { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func open() { opened = true }

    func reached() async throws {
        for _ in 0..<200 where arrivals == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(arrivals > 0)
    }
}

private final class StubWire: URLProtocol, @unchecked Sendable {
    private var work: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        work = Task {
            let reply = await StubServer.reply(to: request)
            guard !Task.isCancelled, let url = request.url else { return }
            switch reply {
            case .failure(let code):
                client?.urlProtocol(self, didFailWithError: URLError(code))
            case .json(let status, let body), .counted(let status, let body, _):
                var headers = ["Content-Type": "application/json"]
                if case .counted(_, _, let total) = reply { headers["Content-Range"] = "*/\(total)" }
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
        }
    }

    override func stopLoading() { work?.cancel() }
}
