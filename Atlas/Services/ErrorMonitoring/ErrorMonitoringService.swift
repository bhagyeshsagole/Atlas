import Foundation

/// Provider-neutral interface for nonfatal production error reporting.
/// Implementations must never attach health values, meal text, names, email,
/// tokens, raw user IDs, or arbitrary server response bodies.
protocol ErrorMonitoringService: Sendable {
    func configure()
    func captureError(_ error: Error, context: ErrorContext)
    func addBreadcrumb(_ breadcrumb: ErrorBreadcrumb)
    func reset()
}

struct ErrorContext: Sendable {
    let feature: String
    let operation: String
    var tags: [String: String] = [:]
    var fingerprint: [String] = []
}

struct ErrorBreadcrumb: Sendable {
    enum Level: String, Sendable, Codable {
        case info
        case warning
    }

    let occurredAt: Date
    let feature: String
    let operation: String
    let level: Level

    init(
        feature: String,
        operation: String,
        level: Level = .info,
        occurredAt: Date = .now
    ) {
        self.occurredAt = occurredAt
        self.feature = feature
        self.operation = operation
        self.level = level
    }
}

struct NoOpErrorMonitoring: ErrorMonitoringService {
    func configure() {}
    func captureError(_ error: Error, context: ErrorContext) {}
    func addBreadcrumb(_ breadcrumb: ErrorBreadcrumb) {}
    func reset() {}
}

/// The single provider swap point. Debug builds intentionally use NoOp so
/// development and tests never upload diagnostic events.
enum ErrorMonitoring {
    #if DEBUG
    static let uploads = false
    private static let service: any ErrorMonitoringService = NoOpErrorMonitoring()
    #else
    static let uploads = true
    private static let service: any ErrorMonitoringService = SupabaseErrorMonitoring()
    #endif

    static func configure() {
        service.configure()
    }

    static func capture(
        _ error: Error,
        feature: String,
        operation: String,
        tags: [String: String] = [:],
        fingerprint: [String] = []
    ) {
        service.captureError(
            error,
            context: ErrorContext(
                feature: feature,
                operation: operation,
                tags: tags,
                fingerprint: fingerprint
            )
        )
    }

    static func breadcrumb(
        feature: String,
        operation: String,
        level: ErrorBreadcrumb.Level = .info
    ) {
        service.addBreadcrumb(
            ErrorBreadcrumb(feature: feature, operation: operation, level: level)
        )
    }

    static func reset() {
        service.reset()
    }
}
