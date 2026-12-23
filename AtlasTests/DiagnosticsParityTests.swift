import Foundation
import Supabase
import Testing
@testable import Atlas

@Suite("F-304 and F-305 error reports", .serialized)
struct DiagnosticsParityTests {
    private struct Leaky: LocalizedError, CustomStringConvertible {
        var errorDescription: String? { description }
        var description: String { "rice and dal, HRV 71, athlete@example.com, Bearer a.b.c" }
    }

    private let context = ErrorContext(feature: "nutrition", operation: "log_meal")

    /// A client whose signed-in account the test can change.
    private func withAccount(_ body: (StubServer, SupabaseClient, @escaping (UUID?) throws -> Void) async throws -> Void) async throws {
        let server = StubServer()
        defer { server.close() }
        server.on("/error_events") { _ in .json(201, "") }
        try await body(server, server.client(), { server.signIn($0) })
    }

    @Test("A report has codes and labels, never the text of the error")
    func contents() throws {
        let account = UUID()
        let event = DiagnosticEvent(Leaky(), context: context, account: account)
        let body = String(decoding: try JSONEncoder().encode(event), as: UTF8.self)
        for secret in ["rice", "HRV", "athlete@example.com", "Bearer", account.uuidString, account.atlasId] {
            #expect(!body.contains(secret), "Found \(secret)")
        }
        #expect(event.error_type.hasSuffix("Leaky"))
        #expect(event.user_hash.count == 24 && event.user_hash == DiagnosticEvent.hash(account))
        #expect(event.user_hash != DiagnosticEvent.hash(UUID()))
        let proxy = DiagnosticEvent(ClaudeProxyError.httpError(statusCode: 429, data: Data("rice".utf8)), context: context, account: account)
        #expect(proxy.error_code == 429)
    }

    @Test("Long labels fit the columns they are stored in")
    func limits() {
        let long = String(repeating: "x", count: 500)
        let tags = Dictionary(uniqueKeysWithValues: (0..<30).map { ("\($0)" + long, long) })
        let event = DiagnosticEvent(NSError(domain: long, code: .max),
                                    context: .init(feature: long, operation: long, tags: tags, fingerprint: Array(repeating: long, count: 20)), account: UUID())
        #expect(event.error_domain.count == 160 && event.feature.count == 64 && event.operation.count == 96)
        #expect(event.error_code == Int(Int32.max))
        #expect(event.tags.count <= 12 && event.fingerprint.count == 8)
        #expect(event.tags.allSatisfy { $0.key.count <= 48 && $0.value.count <= 80 })
        #expect(DiagnosticEvent.isExpected(CancellationError()) && DiagnosticEvent.isExpected(URLError(.cancelled)))
        #expect(!DiagnosticEvent.isExpected(URLError(.timedOut)))
    }

    @Test("A report names the account that had the error, and is dropped after a switch or sign-out")
    func accounts() async throws {
        try await withAccount { server, client, signIn in
            let first = UUID(), second = UUID()
            try signIn(first)
            #expect(client.auth.currentUser?.id == first)
            let reporter = DiagnosticReporter(client: client)
            let event = DiagnosticEvent(URLError(.timedOut), context: context, account: first)
            try signIn(second)
            await reporter.send(event, for: first)
            try signIn(nil)
            await reporter.send(event, for: first)
            #expect(server.calls(to: "/error_events").isEmpty)
            try signIn(first)
            await reporter.send(event, for: first)
            #expect(server.calls(to: "/error_events").first?.json["user_hash"] as? String == DiagnosticEvent.hash(first))
        }
    }

    @Test("Signing out forgets the trail of earlier actions")
    func trail() async throws {
        try await withAccount { server, client, signIn in
            let account = UUID()
            try signIn(account)
            let reporter = DiagnosticReporter(client: client)
            for index in 0..<30 { await reporter.add(.init(feature: "workout", operation: "step_\(index)")) }
            await reporter.send(.init(URLError(.timedOut), context: context, account: account), for: account)
            await reporter.reset()
            await reporter.send(.init(URLError(.timedOut), context: context, account: account), for: account)
            let trails = server.calls(to: "/error_events").map { ($0.json["breadcrumbs"] as? [[String: Any]] ?? []).compactMap { $0["operation"] as? String } }
            #expect(trails.first == (10..<30).map { "step_\($0)" })
            #expect(trails.last == [])
        }
    }

    @Test("An outage sends one report for each kind of failure, then stays silent for five minutes")
    func flood() async throws {
        try await withAccount { server, client, signIn in
            let account = UUID()
            try signIn(account)
            server.on("/error_events") { _ in .failure(.notConnectedToInternet) }
            let reporter = DiagnosticReporter(client: client)
            let now = Date()
            let timeout = DiagnosticEvent(URLError(.timedOut), context: context, account: account)
            for second in 0..<10 { await reporter.send(timeout, for: account, at: now + Double(second)) }
            await reporter.send(.init(URLError(.badServerResponse), context: context, account: account), for: account, at: now)
            #expect(server.calls(to: "/error_events").count == 2)
            await reporter.send(timeout, for: account, at: now + DiagnosticReporter.repeatInterval + 1)
            #expect(server.calls(to: "/error_events").count == 3)
        }
    }

    @Test("Debug builds never upload")
    func debugBuild() {
        #if DEBUG
        ErrorMonitoring.capture(Leaky(), feature: "test", operation: "debug")
        ErrorMonitoring.breadcrumb(feature: "test", operation: "debug")
        ErrorMonitoring.reset()
        #expect(ErrorMonitoring.uploads == false)
        #endif
    }
}
