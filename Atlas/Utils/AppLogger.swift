import OSLog

/// Atlas unified logging categories.
///
/// The app, widget extension, and App Intents run in separate processes. They
/// intentionally share one subsystem so Console and sysdiagnose searches can
/// correlate a flow, while categories preserve the process/service seam.
enum AppLogger {
    static let subsystem = "com.bhagyesh.Atlas"

    static let general = Logger(subsystem: subsystem, category: "general")
    static let nutrition = Logger(subsystem: subsystem, category: "nutrition")
    static let ai = Logger(subsystem: subsystem, category: "ai")
    static let health = Logger(subsystem: subsystem, category: "health")
    static let workout = Logger(subsystem: subsystem, category: "workout")
    static let social = Logger(subsystem: subsystem, category: "social")
    static let widget = Logger(subsystem: subsystem, category: "widget")
    static let intents = Logger(subsystem: subsystem, category: "intents")
    static let auth = Logger(subsystem: subsystem, category: "auth")
    static let notifications = Logger(subsystem: subsystem, category: "notifications")
    static let data = Logger(subsystem: subsystem, category: "data")
    static let ui = Logger(subsystem: subsystem, category: "ui")
}
