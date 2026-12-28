import Foundation

/// Where a widget, web link, notification or Siri request asks Atlas to go.
enum Route: Equatable, Sendable {
    case open(AppDeepLinkRouter.Action)
    case metric(String)
    case workout(UUID)
    case social(SocialDeepLink)
    /// Opens the session that is already running. It never starts one.
    case resume
    /// A place in the new features. `AppDeepLinkRouter.pendingFeature` holds it until its screen takes it.
    case feature(Feature)

    enum Feature: Hashable, Sendable {
        case recovery, journal, timeline, hangboard, projects, pyramid, shoes, gear, swimTest, season, wrapped, sharing, whoop, checkIn, digest, challenges, strength, sports, goals
        case project(UUID), race(UUID), checklist(UUID), studio(workout: UUID?), challenge(UUID), invite(UUID), exercise(UUID), friend(UUID), goal(UUID)
        case log(IntakeEntry.Kind), logWeight

        /// The tab to show behind it, by the numbers of the five earlier tabs.
        var tab: Int {
            switch self {
            case .recovery, .journal, .timeline, .log, .logWeight, .sports, .whoop, .goals, .goal: 0
            case .hangboard, .projects, .project, .pyramid, .shoes, .gear, .swimTest, .season, .race, .checklist, .studio, .strength, .exercise: 1
            case .sharing, .checkIn, .digest, .challenges, .challenge, .invite, .friend: 3
            case .wrapped: 4
            }
        }

        /// The one of the three tabs that it belongs to.
        var home: AppTab {
            switch self {
            case .recovery, .journal, .timeline, .log, .logWeight, .sports, .whoop, .hangboard, .sharing, .checkIn, .digest, .challenges, .challenge, .invite, .friend: .today
            case .projects, .project, .race, .checklist, .season, .goals, .goal: .goals
            case .pyramid, .shoes, .gear, .swimTest, .studio, .strength, .exercise, .wrapped: .progress
            }
        }

        /// The link to this place, for widgets, controls and notifications.
        var url: URL {
            func link(_ path: String, _ id: UUID? = nil) -> URL { URL(string: "atlas://go/\(path)" + (id.map { "?id=\($0.uuidString.lowercased())" } ?? ""))! }
            return switch self {
            case .project(let id): link("projects", id)
            case .race(let id): link("race", id)
            case .checklist(let id): link("checklist", id)
            case .studio(let id): link("studio", id)
            case .challenge(let id): link("challenges", id)
            case .invite(let id): link("invite", id)
            case .exercise(let id): link("strength", id)
            case .friend(let id): link("friend", id)
            case .goal(let id): link("goals", id)
            case .log(let kind): link("log/\(kind.rawValue)")
            case .logWeight: link("log/weight")
            default: link(Self.plain.first { $0.value == self }?.key ?? "timeline")
            }
        }

        private static let plain: [String: Feature] = [
            "recovery": .recovery, "journal": .journal, "timeline": .timeline, "hangboard": .hangboard, "projects": .projects, "pyramid": .pyramid, "shoes": .shoes,
            "gear": .gear, "swim-test": .swimTest, "season": .season, "wrapped": .wrapped, "sharing": .sharing, "whoop": .whoop, "check-in": .checkIn, "digest": .digest,
            "challenges": .challenges, "strength": .strength, "sports": .sports, "goals": .goals,
        ]

        /// Nil for a place or an ID that this version doesn't know.
        init?(path: String, id: UUID?, hasID: Bool) {
            guard id != nil || !hasID else { return nil }
            switch (path, id) {
            case ("projects", let id?): self = .project(id)
            case ("race", let id?): self = .race(id)
            case ("checklist", let id?): self = .checklist(id)
            case ("studio", let id): self = .studio(workout: id)
            case ("challenges", let id?): self = .challenge(id)
            case ("invite", let id?): self = .invite(id)
            case ("strength", let id?): self = .exercise(id)
            case ("friend", let id?): self = .friend(id)
            case ("goals", let id?): self = .goal(id)
            case ("log/weight", nil): self = .logWeight
            case (let path, nil) where path.hasPrefix("log/"):
                guard let kind = IntakeEntry.Kind(rawValue: String(path.dropFirst(4))) else { return nil }
                self = .log(kind)
            case (let path, nil):
                guard let place = Self.plain[path] else { return nil }
                self = place
            default: return nil
            }
        }
    }

    private static let sports: Set<String> = ["lift", "stretch", "climb", "run"]

    /// Reads `atlas://` links. Anything it doesn't know is nil, so a sign-in callback can be tried next.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "atlas", let host = url.host?.lowercased(),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let path = ([host] + url.path.split(separator: "/").map(String.init)).joined(separator: "/")
        // A link can repeat a name. The first value counts.
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        func id(_ name: String) -> UUID? { value(name).flatMap(UUID.init(uuidString:)) }

        if host == "go" {
            guard let place = Feature(path: String(path.dropFirst(3)), id: id("id"), hasID: value("id") != nil) else { return nil }
            self = .feature(place)
            return
        }

        switch path {
        case "home": self = .open(.openTab(0))
        case "stats": self = .open(.openTab(4))
        case "stats/sleep", "stats/hrv", "stats/rhr": self = .metric(String(path.dropFirst(6)))
        case "nutrition": self = .open(.openTab(2))
        case "nutrition/log": self = .open(.logMeal)
        case "profile": self = .open(.openProfile)
        case "history": self = .open(.openHistory(type: value("type")))
        case "history/workout":
            self = id("id").map(Route.workout) ?? .open(.openHistory(type: value("type")))
        case "search": self = .open(.search(term: value("term") ?? ""))
        case "workout/start":
            guard let sport = value("type")?.lowercased(), Self.sports.contains(sport) else { return nil }
            self = .open(.startWorkout(type: sport))
        case "workout/start-template":
            guard let id = id("id") else { return nil }
            self = .open(.startTemplate(id: id))
        case "workout/group":
            guard let id = id("id") else { return nil }
            self = .open(.openWorkoutGroup(id: id))
        case "workout/resume": self = .resume
        case "social/friend-workout":
            // A workout that can't be read is refused, because it would open the wrong one.
            guard let friend = id("friendId"), value("workoutId") == nil || id("workoutId") != nil else { return nil }
            self = .social(.friendWorkout(friendId: friend.atlasId, workoutId: id("workoutId")?.atlasId ?? ""))
        case "social/friend-meal":
            guard let friend = id("friendId") else { return nil }
            self = .social(.friendNutrition(friendId: friend.atlasId))
        case "social/friend-requests": self = .social(.friendRequests)
        case "social/coach-messages": self = .social(.coachMessages)
        default: return nil
        }
    }

    init(_ destination: NotificationRoute.Destination) {
        self = switch destination {
        case .today: .open(.openTab(0))
        case .mealEntry: .open(.logMeal)
        case .resume: .resume
        case .workout: .open(.openTab(1))
        case .shares: .open(.openTab(3))
        case .friendSession(let friend, let workout):
            .social(.friendWorkout(friendId: friend.atlasId, workoutId: workout?.atlasId ?? ""))
        case .friendMeals(let friend): .social(.friendNutrition(friendId: friend.atlasId))
        case .requests: .social(.friendRequests)
        case .messages: .social(.coachMessages)
        case .feature(let place): .feature(place)
        }
    }
}
