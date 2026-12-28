import Foundation
import Observation

/// The connection to WHOOP. The app never has its tokens: the server keeps them and does the talking.
@MainActor @Observable
final class WearableStore {
    enum Connection: Equatable, Sendable {
        case unknown, notConnected, connected(lastSync: Date?), needsSignIn
        /// The owner has to add WHOOP keys on the server first.
        case needsSetup
        /// WHOOP allows an app only so many people until it raises the limit. Apple Health still brings most of the data.
        case full
        case failed(Problem)
    }

    /// What someone can allow on top of seeing their WHOOP data in Atlas. Both are off at first and end with the connection.
    enum Use: String, Codable, CaseIterable, Sendable { case ask, assistants }

    private(set) var connection = Connection.unknown
    private(set) var isWorking = false
    private(set) var uses: Set<Use>
    /// Taken back on this phone, and the server hasn't heard it yet.
    private(set) var unsent: Set<Use>
    /// Height, weight and the highest pulse, as WHOOP has them.
    private(set) var body: Tables.ConnectionRow?
    private let context: AthleteContext

    init(_ context: AthleteContext) {
        self.context = context
        uses = context.setting("whoopUses", [])
        unsent = context.setting("whoopUsesUnsent", [])
    }

    func load() async {
        do { show(try await row()) } catch { fail(error) }
        await sendWithdrawals()
    }

    private func row() async throws -> Tables.ConnectionRow? { try await context.backend.rows(Tables.connections).first { $0.provider == "whoop" } }

    private func show(_ row: Tables.ConnectionRow?) {
        let next = row.map { $0.status == "needs_sign_in" ? Connection.needsSignIn : .connected(lastSync: $0.lastSyncAt) } ?? .notConnected
        if next != connection { connection = next }
        if row != body { body = row }
        // What was taken back here stays off, even if the server doesn't know it yet.
        if row == nil { unsent = [] }
        uses = Set(Use.allCases.filter { ($0 == .ask ? row?.askAt : row?.assistantsAt) != nil }).subtracting(unsent)
        keepUses()
    }

    private struct Request: Encodable, Sendable {
        var action: String, code: String? = nil, state: String? = nil, days: Int? = nil
        /// The person read what Atlas keeps before they tapped the button.
        var consent: Bool? = nil
        var ask: Bool? = nil, assistants: Bool? = nil
    }

    /// The address of WHOOP's own sign-in page. Nil when nobody else can connect right now, and `connection` says so.
    func startSignIn() async -> URL? {
        struct Answer: Decodable { var url: URL?, full: Bool? }
        guard let answer = await work({ try await $0.invoke("whoop-connect", Request(action: "start"), as: Answer.self) }) else { return nil }
        if answer.full == true { connection = .full } else if answer.url == nil { connection = .failed(.unreadable) }
        return answer.url
    }

    /// The link that WHOOP sends back to the app.
    func finishSignIn(_ callback: URL) async {
        struct Answer: Decodable { var status: String }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard callback.scheme == "atlas", callback.host() == "whoop", let code = value("code"), let state = value("state") else {
            // The athlete closed the page or said no. Anything else is WHOOP's error, and the page has to say that it didn't work.
            guard let error = value("error"), error != "access_denied" else { return await load() }
            connection = .failed(.other)
            return
        }
        guard await work({ try await $0.invoke("whoop-connect", Request(action: "finish", code: code, state: state, consent: true), as: Answer.self) }) != nil else { return }
        await sync(days: 60)
    }

    func sync(days: Int = 7) async {
        guard await work({ try await $0.invoke("whoop-connect", Request(action: "sync", days: days), as: JSONText.self) }) != nil else { return }
        await load()
    }

    /// WHOOP announces nights and workouts by itself, but not the strain and steps of a running day. So Atlas asks again after a few hours.
    /// True when newer days can have arrived. A failure stays silent, because nobody asked for this.
    func keepCurrent() async -> Bool {
        guard !isWorking else { return false }
        do { show(try await row()) } catch { return false }
        await sendWithdrawals()
        guard case .connected(let last) = connection, last.map({ context.now().timeIntervalSince($0) > 3 * 3_600 }) ?? true, !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        guard (try? await context.backend.invoke("whoop-connect", Request(action: "sync", days: 2), as: JSONText.self)) != nil else { return false }
        do { show(try await row()) } catch {}
        return true
    }

    /// Ends the access at WHOOP and deletes what came from it.
    func disconnect() async {
        guard await work({ try await $0.invoke("whoop-connect", Request(action: "disconnect"), as: JSONText.self) }) != nil else { return }
        await load()
    }

    // MARK: - What Atlas may do with it

    /// Taking it back counts on this phone at once. Allowing it counts when the server has saved it. False when the server didn't answer.
    @discardableResult func allow(_ use: Use, _ isAllowed: Bool) async -> Bool {
        if !isAllowed {
            uses.remove(use)
            unsent.insert(use)
            keepUses()
        }
        guard await send(use, isAllowed) else { return false }
        unsent.remove(use)
        if isAllowed { uses.insert(use) }
        keepUses()
        return true
    }

    private func send(_ use: Use, _ isAllowed: Bool) async -> Bool {
        guard !isWorking else { return false }
        isWorking = true
        defer { isWorking = false }
        let request = Request(action: "allow", ask: use == .ask ? isAllowed : nil, assistants: use == .assistants ? isAllowed : nil)
        return (try? await context.backend.invoke("whoop-connect", request, as: JSONText.self)) != nil
    }

    private func sendWithdrawals() async {
        for use in unsent where await send(use, false) { unsent.remove(use) }
        keepUses()
    }

    private func keepUses() {
        context.set(uses, "whoopUses")
        context.set(unsent, "whoopUsesUnsent")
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
