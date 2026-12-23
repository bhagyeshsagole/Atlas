import CryptoKit
import Foundation
import Supabase

/// What a nonfatal report may contain. Every field is a fixed label, a code or a version,
/// because error text can repeat URLs, server replies or what an athlete wrote.
struct DiagnosticEvent: Encodable, Equatable, Sendable {
    let user_hash: String
    let occurred_at: String
    let app_version: String
    let build_number: String
    var environment = "production"
    let error_type: String
    let error_domain: String
    let error_code: Int
    let feature: String
    let operation: String
    let tags: [String: String]
    let fingerprint: [String]
    var breadcrumbs: [Crumb] = []

    struct Crumb: Encodable, Equatable, Sendable {
        let occurred_at: String
        let feature: String
        let operation: String
        let level: String

        init(_ crumb: ErrorBreadcrumb) {
            occurred_at = timestamp(crumb.occurredAt)
            feature = String(crumb.feature.prefix(64))
            operation = String(crumb.operation.prefix(96))
            level = crumb.level.rawValue
        }
    }

    init(_ error: any Error, context: ErrorContext, account: UUID, date: Date = .now, bundle: Bundle = .main) {
        let bridged = error as NSError
        user_hash = Self.hash(account)
        occurred_at = timestamp(date)
        app_version = String((bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown").prefix(40))
        build_number = String((bundle.infoDictionary?["CFBundleVersion"] as? String ?? "unknown").prefix(40))
        error_type = String(String(reflecting: Swift.type(of: error)).prefix(160))
        error_domain = String(bridged.domain.prefix(160))
        error_code = Int(Int32(clamping: bridged.code))
        feature = String(context.feature.prefix(64))
        operation = String(context.operation.prefix(96))
        tags = Dictionary(context.tags.sorted { $0.key < $1.key }.prefix(12).map {
            (String($0.key.prefix(48)), String($0.value.prefix(80)))
        }, uniquingKeysWith: { first, _ in first })
        fingerprint = context.fingerprint.prefix(8).map { String($0.prefix(80)) }
    }

    /// The same failure in the same place, whatever its time.
    var signature: String { [feature, operation, error_domain, String(error_code)].joined(separator: "|") }

    /// Leaving a screen cancels its requests. That is expected, so it is not reported.
    static func isExpected(_ error: any Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    static func hash(_ account: UUID) -> String {
        SHA256.hash(data: Data(account.atlasId.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

private func timestamp(_ date: Date) -> String { date.formatted(.iso8601) }

/// Sends reports for the account that was signed in when the error happened.
actor DiagnosticReporter {
    static let repeatInterval: TimeInterval = 5 * 60
    private static let crumbLimit = 20

    private let client: SupabaseClient
    private var crumbs: [ErrorBreadcrumb] = []
    private var lastSent: [String: Date] = [:]

    init(client: SupabaseClient) { self.client = client }

    func add(_ crumb: ErrorBreadcrumb) {
        crumbs.append(crumb)
        if crumbs.count > Self.crumbLimit { crumbs.removeFirst(crumbs.count - Self.crumbLimit) }
    }

    /// Sign-out forgets the trail, so the next account's reports never include it.
    func reset() {
        crumbs.removeAll()
        lastSent.removeAll()
    }

    func send(_ event: DiagnosticEvent, for account: UUID, at date: Date = .now) async {
        guard client.auth.currentUser?.id == account else { return }
        if let last = lastSent[event.signature], date.timeIntervalSince(last) < Self.repeatInterval { return }
        lastSent[event.signature] = date
        var event = event
        event.breadcrumbs = crumbs.map(DiagnosticEvent.Crumb.init)
        // A failed report is dropped. Reporting it would start a loop.
        _ = try? await client.from("error_events").insert(event).execute()
    }
}
