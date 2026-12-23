import OSLog

/// Unified logger owned by the widget process.
///
/// It shares the app subsystem for cross-process searches while retaining a
/// widget category. Keep private snapshot values out of public interpolations.
enum WidgetLogger {
    static let log = Logger(subsystem: "com.bhagyesh.Atlas", category: "widget")
}
