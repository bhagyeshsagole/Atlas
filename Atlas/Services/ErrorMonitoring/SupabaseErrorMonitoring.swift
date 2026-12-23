import Foundation
import Supabase

/// Reports nonfatal errors from Release builds to Supabase.
/// `DiagnosticEvent` decides what a report may contain.
final class SupabaseErrorMonitoring: ErrorMonitoringService, Sendable {
    private let client: SupabaseClient
    private let reporter: DiagnosticReporter

    init(client: SupabaseClient = SupabaseService.shared.client) {
        self.client = client
        reporter = DiagnosticReporter(client: client)
    }

    func configure() {}

    func captureError(_ error: Error, context: ErrorContext) {
        guard !DiagnosticEvent.isExpected(error), let account = client.auth.currentUser?.id else { return }
        let event = DiagnosticEvent(error, context: context, account: account)
        Task { await reporter.send(event, for: account) }
    }

    func addBreadcrumb(_ breadcrumb: ErrorBreadcrumb) {
        Task { await reporter.add(breadcrumb) }
    }

    func reset() {
        Task { await reporter.reset() }
    }
}
