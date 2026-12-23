import Foundation

// MARK: - HistoryRouter
// Lightweight cross-tab coordinator: lets the Stats page jump to the History
// tab pre-filtered to a workout type.

@MainActor
@Observable
final class HistoryRouter {
    static let shared = HistoryRouter()
    private init() {}

    /// Tab the app should switch to (1 == History). Cleared after handling.
    var requestedTab: Int? = nil
    /// Workout type to pre-select in the History feed. Cleared after handling.
    var pendingFilterType: String? = nil

    func openHistory(type: String) {
        pendingFilterType = type
        requestedTab = 1
    }
}
