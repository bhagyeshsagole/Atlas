import AppIntents
import Foundation

/// What runs behind the three tabs of one signed-in account. Create a new one for each account.
@MainActor
@Observable
final class AppShell {
    /// A page that had a tab of its own before. A link opens it inside one of the three.
    enum Page: Hashable, Sendable { case history, nutrition, friends }

    enum Sheet: Identifiable, Hashable {
        /// The workout picker. At most one of the three is set, and it says where the picker opens.
        case startWorkout(type: String? = nil, template: UUID? = nil, group: UUID? = nil)
        /// The meal form. `AppDeepLinkRouter` holds the photo, text or camera request that came with it.
        case logMeal
        case profile
        var id: Self { self }
    }

    /// Something that is read when its page opens for the first time. Only Today is read without a visit.
    enum Part: Hashable, CaseIterable, Sendable {
        /// The stores: day shapes, body, food, training and goals.
        case today
        /// The older values of Home, such as the written insight.
        case home
        case history, stats, runs, people

        /// Reading again sooner than this many seconds brings nothing new.
        var limit: TimeInterval { self == .today ? 300 : 60 }
    }

    /// The reads behind the parts. Tests replace them.
    struct Work {
        var load: (Part, UUID) async -> Void
        var refresh: (Part, UUID) async -> Void
    }

    let account: UUID
    let home: HomeViewModel
    let progress: ProgressViewModel

    var tab = AppTab.today {
        didSet {
            // The page ends this measurement when it can be read.
            if tab != oldValue { Speed.begin(.tab) }
            visited.insert(tab)
            Task { await readTab() }
        }
    }
    /// Build a tab on its first visit and then keep it, so it returns with its scroll position and open screens.
    private(set) var visited: Set<AppTab> = [.today]
    /// The page that a link asked for in the current tab. The tab opens it and sets this back to nil.
    var page: Page?
    var sheet: Sheet?

    private let work: Work
    @ObservationIgnored private var readAt: [Part: Date] = [:]
    @ObservationIgnored private var reading: Set<Part> = []

    init(account: UUID, home: HomeViewModel? = nil, progress: ProgressViewModel? = nil, words: @escaping @MainActor (AlertPlan.Item) -> AlertScheduler.Words? = AthleteAlerts.words, work: Work? = nil) {
        let home = home ?? HomeViewModel(), progress = progress ?? ProgressViewModel()
        self.account = account
        self.home = home
        self.progress = progress
        self.work = work ?? Work { part, account in
            switch part {
            case .today: await AthleteSession.shared.refresh(words: words)
            case .home: await home.loadAll(userId: account)
            case .history: await WorkoutFeedService.shared.loadFeedIfNeeded(userId: account)
            case .stats: await progress.loadIfNeeded(userId: account)
            case .runs: await progress.loadHKRunStats()
            case .people:
                await MessagesService.shared.start(userId: account.atlasId)
                await SocialService.shared.load(userId: account.atlasId)
                await SocialNotificationService.shared.start(userId: account.atlasId)
            }
        } refresh: { part, account in
            switch part {
            case .today: await AthleteSession.shared.refresh(words: words)
            case .home:
                await home.refresh(userId: account)
                AtlasShortcuts.updateAppShortcutParameters()
            case .history: await WorkoutFeedService.shared.refresh(userId: account)
            case .stats: await progress.loadIfNeeded(userId: account)
            case .runs: await progress.loadHKRunStats()
            // Messages arrive on their own, and friends load again on their page.
            case .people: break
            }
        }
    }

    // MARK: - Reading in order

    /// Reads Today first and alone. Everything else on the first screen follows, and then every 90 seconds what is visible
    /// is read again until the task is canceled. Use it in `.task(id: shell.account)`.
    func run() async {
        await need(.today)
        async let home: Void = need(.home)
        async let people: Void = need(.people)
        _ = await (home, people)
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(90)) } catch { return }
            await readTab()
        }
    }

    /// Call it when a page appears. The first visit reads its part. A later one reads it again when it is old.
    func need(_ part: Part, now: Date = .now) async { await read(part, ifOlderThan: part.limit, now: now) }

    /// Call it when the app becomes active. The first read counts, so a launch doesn't read everything twice.
    func becameActive(now: Date = .now) async {
        AthleteSession.shared.becameActive()
        await readTab(ifOlderThan: 15, now: now)
    }

    /// Reads the visible parts again now, for example after a climbing session was saved.
    func refresh(now: Date = .now) async { await readTab(ifOlderThan: 0, now: now) }

    /// What the current tab shows. A hidden tab reads nothing.
    private var visible: [Part] {
        switch tab {
        case .today: [.today, .home] + opened([.history])
        case .goals: [.today]
        case .progress: [.stats] + opened([.history, .runs])
        }
    }

    private func opened(_ parts: [Part]) -> [Part] { parts.filter { readAt[$0] != nil } }

    private func readTab(ifOlderThan seconds: TimeInterval? = nil, now: Date = .now) async {
        // On a cold start `run` reads Today alone, and nothing may overtake it.
        guard readAt[.today] != nil, !reading.contains(.today) || tab != .today else { return }
        await withTaskGroup(of: Void.self) { group in
            for part in visible { group.addTask { await self.read(part, ifOlderThan: seconds ?? part.limit, now: now) } }
        }
    }

    private func read(_ part: Part, ifOlderThan seconds: TimeInterval, now: Date) async {
        let last = readAt[part]
        guard last.map({ now.timeIntervalSince($0) >= seconds }) ?? true, reading.insert(part).inserted else { return }
        defer { reading.remove(part) }
        readAt[part] = now
        if last == nil { await work.load(part, account) } else { await work.refresh(part, account) }
    }

    // MARK: - Links

    /// Where the numbers of the five earlier tabs lead now. They live on in links, widgets, notifications and Shortcuts.
    static func place(_ number: Int) -> (tab: AppTab, page: Page?)? {
        switch number {
        case 0: (.today, nil)
        case 1: (.progress, .history)
        case 2: (.today, .nutrition)
        case 3: (.today, .friends)
        case 4: (.progress, nil)
        default: nil
        }
    }

    /// Opens what a link, widget, Shortcut, notification or another tab asked for. Call it when the shell appears
    /// and when `router.pendingAction` or `history.requestedTab` changes.
    func follow(_ router: AppDeepLinkRouter = .shared, _ history: HistoryRouter = .shared) {
        if let requested = history.requestedTab {
            history.requestedTab = nil
            open(requested)
        }
        guard let action = router.pendingAction else { return }
        router.pendingAction = nil
        switch action {
        case .openTab(let number):
            // The place itself opens from `pendingFeature`, in the tab it belongs to.
            if let place = router.pendingFeature, place.tab == number { (tab, page) = (place.home, nil) } else { open(number) }
        case .startWorkout(let type): sheet = .startWorkout(type: type)
        case .startTemplate(let id): sheet = .startWorkout(template: id)
        case .openWorkoutGroup(let id): sheet = .startWorkout(group: id)
        case .openProfile: sheet = .profile
        case .openHistory(let type):
            if let type { history.pendingFilterType = type }
            (tab, page) = (.progress, .history)
        case .search(let term):
            router.pendingSearchTerm = term
            (tab, page) = (.progress, .history)
        case .logMeal, .logMealPhoto:
            (tab, page) = (.today, nil)
            sheet = .logMeal
        }
    }

    private func open(_ number: Int) { Self.place(number).map { (tab, page) = ($0.tab, $0.page) } }

    /// Requests, shared items and unread messages, for the badge on the way to friends.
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
