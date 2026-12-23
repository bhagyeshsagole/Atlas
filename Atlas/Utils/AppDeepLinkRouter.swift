import Foundation

@MainActor
@Observable
final class AppDeepLinkRouter {
    enum Action: Equatable {
        case startWorkout(type: String)
        case startTemplate(id: UUID)
        case openWorkoutGroup(id: UUID)
        case openTab(Int)
        case openProfile
        case openHistory(type: String?)
        case search(term: String)
        case logMeal
        case logMealPhoto
    }

    static let shared = AppDeepLinkRouter()

    private let social: SocialService

    init(social: SocialService = .shared) { self.social = social }

    // MARK: - Universal Links
    //
    // Atlas shares the personal domain `bhagyeshsagole.com` with the rest of the
    // site, so every app link is namespaced under `/atlas/*` (matching the AASA
    // in AtlasCoach) to avoid hijacking normal web routes. A universal link is
    // normalized into the equivalent `atlas://` URL and then handled by exactly
    // the same code paths as the custom scheme — one routing table, two entry
    // points. `atlas://` stays the widget/Siri-internal scheme.

    static let universalLinkHosts: Set<String> = [
        "bhagyeshsagole.com",
        "www.bhagyeshsagole.com",
    ]
    private static let universalLinkNamespace = "atlas"

    /// Converts `https://bhagyeshsagole.com/atlas/<first>/<rest>?query` into
    /// `atlas://<first>/<rest>?query`. Returns nil for anything that isn't an
    /// Atlas universal link (wrong host, missing `/atlas` prefix, or bare root).
    static func normalizeUniversalLink(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host?.lowercased(), universalLinkHosts.contains(host),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }

        var segments = components.path.split(separator: "/").map(String.init)
        guard segments.first?.lowercased() == universalLinkNamespace else { return nil }
        segments.removeFirst()
        guard let first = segments.first else { return nil }
        let rest = segments.dropFirst().joined(separator: "/")

        components.scheme = "atlas"
        components.user = nil
        components.password = nil
        components.port = nil
        components.host = first
        components.path = rest.isEmpty ? "" : "/" + rest
        components.fragment = nil
        return components.url
    }

    var pendingAction: Action?
    var pendingHealthMetric: String?
    var pendingSearchTerm: String?
    var pendingMealDescription: String?
    /// JPEG bytes stashed by the "Log Meal Photo" Shortcut so the home meal-log
    /// pop-up can open with the captured photo already attached.
    var pendingMealPhoto: Data?
    /// Opens the in-app camera when the photo Shortcut has no upstream image.
    var pendingMealCameraCapture = false

    /// A new feature that a link asked for. Its screen takes it and sets it back to nil.
    var pendingFeature: Route.Feature?
    /// The workout a widget or alert pointed at, for the History screen to open once.
    var pendingWorkoutID: UUID?
    /// When the workout in a finished-workout prompt started, so its details go on the right day.
    var pendingWorkoutStart: Date?

    private var account: UUID?
    /// A tapped notification that names its account, held until someone is signed in.
    private var waiting: NotificationRoute?

    /// False when the link isn't a route, so the caller can try it as a sign-in callback.
    func route(_ url: URL) -> Bool {
        guard let route = Route(url) else { return false }
        go(to: route)
        return true
    }

    /// Opens a tapped notification, unless it was meant for another account on this device.
    func receive(_ route: NotificationRoute) {
        guard let owner = route.owner else { return go(to: route) }
        if account == nil {
            waiting = route
        } else if account == owner {
            go(to: route)
        }
    }

    /// Runs before the first signed-in screen, which then uses anything that is still pending.
    func open(_ account: UUID) {
        self.account = account
        let held = waiting
        waiting = nil
        if let held { receive(held) }
    }

    /// Nothing one account asked for may open for the next one.
    /// A link tapped while nobody was signed in stays, because the sign-in it needs comes next.
    func forget() {
        guard account != nil else { return }
        account = nil
        waiting = nil
        pendingAction = nil
        pendingHealthMetric = nil
        pendingSearchTerm = nil
        pendingMealDescription = nil
        pendingMealPhoto = nil
        pendingMealCameraCapture = false
        pendingWorkoutID = nil
        pendingWorkoutStart = nil
        pendingFeature = nil
    }

    /// Starting while a session is running would replace it, so the running one opens.
    func start(_ action: Action) {
        guard !ActiveSession.resume() else { return }
        pendingAction = action
    }

    private func go(to route: NotificationRoute) {
        go(to: Route(route.destination))
        if case .workout(let start) = route.destination { pendingWorkoutStart = start }
    }

    private func go(to route: Route) {
        switch route {
        case .open(let action):
            switch action {
            case .startWorkout, .startTemplate: start(action)
            default: pendingAction = action
            }
        case .metric(let name):
            pendingHealthMetric = name
            pendingAction = .openTab(0)
        case .workout(let id):
            pendingWorkoutID = id
            pendingAction = .openHistory(type: nil)
        case .social(let link):
            social.open(link)
            pendingAction = .openTab(3)
        case .feature(let place):
            pendingFeature = place
            pendingAction = .openTab(place.tab)
        case .resume:
            WorkoutSessionManager.shared.resume()
            ClimbingSessionManager.shared.resume()
        }
    }
}
