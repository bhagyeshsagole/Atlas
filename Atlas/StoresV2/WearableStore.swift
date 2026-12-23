import Foundation
import Observation

/// The connection to WHOOP. The app never has its tokens: the server keeps them and does the talking.
@MainActor @Observable
final class WearableStore {
    enum Connection: Equatable, Sendable {
        case unknown, notConnected, connected(lastSync: Date?), needsSignIn
        /// The owner has to add WHOOP keys on the server first.
        case needsSetup
        case failed(Problem)
    }

    private(set) var connection = Connection.unknown
    private(set) var isWorking = false
    private let context: AthleteContext

    init(_ context: AthleteContext) { self.context = context }

    func load() async {
        do {
            let row = try await context.backend.rows(Tables.connections).first { $0.provider == "whoop" }
            connection = row.map { $0.status == "needs_sign_in" ? .needsSignIn : .connected(lastSync: $0.lastSyncAt) } ?? .notConnected
        } catch { fail(error) }
    }

    private struct Request: Encodable, Sendable { var action: String, code: String? = nil, state: String? = nil, days: Int? = nil }

    /// The address of WHOOP's own sign-in page.
    func startSignIn() async -> URL? {
        struct Answer: Decodable { var url: URL }
        return await work { try await $0.invoke("whoop-connect", Request(action: "start"), as: Answer.self).url }
    }

    /// The link that WHOOP sends back to the app.
    func finishSignIn(_ callback: URL) async {
        struct Answer: Decodable { var status: String }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard callback.scheme == "atlas", callback.host() == "whoop", let code = value("code"), let state = value("state") else {
            // The athlete closed the page or said no.
            return await load()
        }
        guard await work({ try await $0.invoke("whoop-connect", Request(action: "finish", code: code, state: state), as: Answer.self) }) != nil else { return }
        await sync(days: 60)
    }

    func sync(days: Int = 7) async {
        guard await work({ try await $0.invoke("whoop-connect", Request(action: "sync", days: days), as: JSONText.self) }) != nil else { return }
        await load()
    }

    /// Ends the access at WHOOP and deletes what came from it.
    func disconnect() async {
        guard await work({ try await $0.invoke("whoop-connect", Request(action: "disconnect"), as: JSONText.self) }) != nil else { return }
        await load()
    }

    private func work<Answer>(_ request: (any AthleteBackend) async throws -> Answer) async -> Answer? {
        guard !isWorking else { return nil }
        isWorking = true
        defer { isWorking = false }
        do { return try await request(context.backend) } catch { fail(error); return nil }
    }

    private func fail(_ error: any Error) {
        switch Problem(error) {
        case nil: break
        case .needsSetup, .notDeployed: connection = .needsSetup
        case .signedOut: connection = .needsSignIn
        case let problem?: connection = .failed(problem)
        }
    }
}
