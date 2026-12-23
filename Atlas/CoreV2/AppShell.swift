import AppIntents
import Foundation

/// What runs behind the tabs of one signed-in account. Create a new one for each account.
@MainActor
@Observable
final class AppShell {
    /// The raw values are the numbers in links, widgets and Shortcuts, so they can't change.
    enum Tab: Int, CaseIterable, Identifiable {
        case home, history, nutrition, socials, stats
        var id: Self { self }
    }

    enum Sheet: Identifiable, Hashable {
        /// The workout picker. At most one of the three is set, and it says where the picker opens.
        case startWorkout(type: String? = nil, template: UUID? = nil, group: UUID? = nil)
        /// The meal form. `AppDeepLinkRouter` holds the photo, text or camera request that came with it.
        case logMeal
        case profile
        var id: Self { self }
    }

    /// The reads behind the tabs. Tests replace them.
    struct Work {
        var start: (UUID) async -> Void
        var refresh: (UUID) async -> Void
    }

    let account: UUID
    let home: HomeViewModel
    let progress: ProgressViewModel

    var tab = Tab.home { didSet { visited.insert(tab) } }
    /// Build a tab on its first visit and then keep it, so it returns with its scroll position and open screens.
    private(set) var visited: Set<Tab> = [.home]
    var sheet: Sheet?

    private let work: Work
    private var readAt: Date?

    init(account: UUID, home: HomeViewModel? = nil, progress: ProgressViewModel? = nil, work: Work? = nil) {
        let home = home ?? HomeViewModel(), progress = progress ?? ProgressViewModel()
        self.account = account
        self.home = home
        self.progress = progress
        self.work = work ?? Work { account in
            async let vitals: () = home.loadAll(userId: account)
            async let history: () = WorkoutFeedService.shared.loadFeedIfNeeded(userId: account)
            async let meals: () = NutritionService.shared.loadTodayIfNeeded(userId: account)
            async let stats: () = progress.loadIfNeeded(userId: account)
            async let people: () = Self.connect(account)
            _ = await (vitals, history, meals, stats, people)
            await progress.loadHKRunStats()
        } refresh: { account in
            async let vitals: () = home.refresh(userId: account)
            async let history: () = WorkoutFeedService.shared.refresh(userId: account)
            _ = await (vitals, history)
            AtlasShortcuts.updateAppShortcutParameters()
        }
    }

    private static func connect(_ account: UUID) async {
        await MessagesService.shared.start(userId: account.atlasId)
        await SocialService.shared.load(userId: account.atlasId)
        await SocialNotificationService.shared.start(userId: account.atlasId)
    }

    // MARK: - Fresh data

    /// Loads the tabs, then refreshes them every 90 seconds until the task is canceled. Use it in `.task(id: shell.account)`.
    func run() async {
        readAt = .now
        await work.start(account)
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            await refreshIfOlder(than: 60)
        }
    }

    /// Call it when the app becomes active. The first load counts, so a launch doesn't read everything twice.
    func becameActive(now: Date = .now) async { await refreshIfOlder(than: 15, now: now) }

    /// Reads again now, for example after a climbing session was saved.
    func refresh(now: Date = .now) async {
        readAt = now
        await work.refresh(account)
    }

    private func refreshIfOlder(than seconds: TimeInterval, now: Date = .now) async {
        guard readAt.map({ now.timeIntervalSince($0) >= seconds }) ?? true else { return }
        await refresh(now: now)
    }

    // MARK: - Links

    /// Opens what a link, widget, Shortcut, notification or another tab asked for. Call it when the shell appears
    /// and when `router.pendingAction` or `history.requestedTab` changes.
    func follow(_ router: AppDeepLinkRouter = .shared, _ history: HistoryRouter = .shared) {
        if let requested = history.requestedTab {
            history.requestedTab = nil
            Tab(rawValue: requested).map { tab = $0 }
        }
        guard let action = router.pendingAction else { return }
        router.pendingAction = nil
        switch action {
        case .openTab(let number): Tab(rawValue: number).map { tab = $0 }
        case .startWorkout(let type): sheet = .startWorkout(type: type)
        case .startTemplate(let id): sheet = .startWorkout(template: id)
        case .openWorkoutGroup(let id): sheet = .startWorkout(group: id)
        case .openProfile: sheet = .profile
        case .openHistory(let type):
            if let type { history.pendingFilterType = type }
            tab = .history
        case .search(let term):
            router.pendingSearchTerm = term
            tab = .history
        case .logMeal, .logMealPhoto:
            tab = .home
            sheet = .logMeal
        }
    }

    /// Requests, shared items and unread messages on the Socials tab.
    static func waiting(_ social: SocialService = .shared, _ messages: MessagesService = .shared) -> Int {
        social.incomingRequests.count + social.pendingShares.count + messages.unreadCount
    }
}

// MARK: - Pinned template groups

/// The template groups an athlete keeps on Home.
struct PinnedTemplateGroups {
    let account: UUID
    var defaults = UserDefaults.standard

    private static func key(_ account: UUID) -> String { "home.templateGroupIds." + account.atlasId }

    /// In the order they were pinned. Groups that were deleted are left out.
    /// Before the first change it uses the pins of the earlier version, which every account on the device shared.
    func pinned(among groups: [TemplateGroup]) -> [TemplateGroup] {
        let saved = defaults.stringArray(forKey: Self.key(account)) ?? defaults.stringArray(forKey: "home.templateGroupIds")
            ?? defaults.string(forKey: "home.templateGroupId").map { [$0] } ?? []
        var seen: Set<UUID> = []
        return saved.compactMap(UUID.init).filter { seen.insert($0).inserted }.compactMap { id in groups.first { $0.id == id } }
    }

    func pin(_ groups: [TemplateGroup]) { defaults.set(groups.map(\.id.atlasId), forKey: Self.key(account)) }

    static func remove(for account: UUID, defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key(account)) }
}
