import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-019…F-026 what runs behind the tabs", .serialized)
struct AppShellTests {
    private final class Count { var loads: [AppShell.Part] = [], refreshes: [AppShell.Part] = [] }

    private func shell(_ count: Count = Count(), account: UUID = UUID(), today: @escaping () async -> Void = {}) -> AppShell {
        AppShell(account: account, work: .init(load: { part, _ in
            count.loads.append(part)
            if part == .today { await today() }
        }, refresh: { part, _ in count.refreshes.append(part) }))
    }

    private func wait(until isDone: () -> Bool) async throws {
        for _ in 0..<400 where !isDone() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isDone())
    }

    @Test("A visited tab stays, and the others wait for their first visit")
    func visited() {
        let shell = self.shell()
        #expect(shell.tab == .today && shell.visited == [.today])
        shell.tab = .progress
        shell.tab = .today
        #expect(shell.visited == [.today, .progress])
    }

    @Test("Each request opens its tab, page or sheet once", arguments: [
        (AppDeepLinkRouter.Action.openTab(0), AppTab.today, nil, nil),
        (.openTab(1), .progress, .history, nil),
        (.openTab(2), .today, .nutrition, nil),
        (.openTab(3), .today, .friends, nil),
        (.openTab(4), .progress, nil, nil),
        (.openTab(9), .goals, nil, nil),
        (.openProfile, .goals, nil, AppShell.Sheet.profile),
        (.startWorkout(type: "run"), .goals, nil, .startWorkout(type: "run")),
        (.openHistory(type: "lift"), .progress, .history, nil),
        (.search(term: "bench"), .progress, .history, nil),
        (.logMeal, .today, nil, .logMeal),
        (.logMealPhoto, .today, nil, .logMeal)
    ] as [(AppDeepLinkRouter.Action, AppTab, AppShell.Page?, AppShell.Sheet?)])
    func follow(action: AppDeepLinkRouter.Action, tab: AppTab, page: AppShell.Page?, sheet: AppShell.Sheet?) {
        let shell = self.shell(), router = AppDeepLinkRouter(), history = HistoryRouter.shared
        defer { history.pendingFilterType = nil }
        shell.tab = .goals
        router.pendingAction = action
        shell.follow(router, history)
        #expect(shell.tab == tab && shell.page == page && shell.sheet == sheet && router.pendingAction == nil)
        if case .search(let term) = action { #expect(router.pendingSearchTerm == term) }
        if case .openHistory(let type) = action { #expect(history.pendingFilterType == type) }
        (shell.sheet, shell.page) = (nil, nil)
        shell.follow(router, history)
        #expect(shell.sheet == nil && shell.page == nil)
    }

    @Test("Every place in the app opens in its tab from its link", arguments: [
        Route.Feature.recovery, .journal, .timeline, .hangboard, .projects, .pyramid, .shoes, .gear, .swimTest, .season, .wrapped, .sharing, .whoop, .checkIn, .digest, .challenges,
        .strength, .sports, .goals, .goal(UUID()), .project(UUID()), .race(UUID()), .checklist(UUID()), .studio(workout: nil), .studio(workout: UUID()), .challenge(UUID()), .invite(UUID()), .exercise(UUID()),
        .friend(UUID()), .log(.water), .log(.caffeine), .logWeight
    ])
    func feature(_ place: Route.Feature) {
        let shell = self.shell(), router = AppDeepLinkRouter()
        shell.page = .friends
        #expect(router.route(place.url))
        shell.follow(router, HistoryRouter.shared)
        #expect(shell.tab == place.home && shell.page == nil && router.pendingFeature == place)
    }

    @Test("Stats can open History")
    func history() {
        let shell = self.shell(), history = HistoryRouter.shared
        defer { history.pendingFilterType = nil }
        history.openHistory(type: "run")
        shell.follow(AppDeepLinkRouter(), history)
        #expect(shell.tab == .progress && shell.page == .history && history.requestedTab == nil && history.pendingFilterType == "run")
    }

    @Test("Today loads alone, and a tab reads on its first visit")
    func order() async throws {
        let count = Count(), gate = AsyncStream.makeStream(of: Void.self)
        let shell = self.shell(count) { for await _ in gate.stream { break } }
        let run = Task { await shell.run() }
        defer { run.cancel() }
        try await wait { !count.loads.isEmpty }
        try await Task.sleep(for: .milliseconds(50))
        #expect(count.loads == [.today])
        gate.continuation.yield()
        try await wait { count.loads.count == 3 }
        #expect(Set(count.loads) == [.today, .home, .people])
        shell.tab = .progress
        try await wait { count.loads.contains(.stats) }
        await shell.need(.history)
        await shell.need(.history)
        #expect(count.loads.count == 5 && count.refreshes.isEmpty)
    }

    @Test("Coming back reads what is visible again after 15 seconds, and a hidden tab reads nothing")
    func refresh() async throws {
        let count = Count(), shell = self.shell(count)
        let run = Task { await shell.run() }
        try await wait { count.loads.count == 3 }
        await shell.becameActive()
        #expect(count.refreshes.isEmpty)
        await shell.becameActive(now: .now.addingTimeInterval(20))
        await shell.becameActive(now: .now.addingTimeInterval(25))
        #expect(Set(count.refreshes) == [.today, .home] && count.refreshes.count == 2)
        shell.tab = .goals
        await shell.becameActive(now: .now.addingTimeInterval(60))
        #expect(count.refreshes.filter { $0 == .home }.count == 1 && count.refreshes.filter { $0 == .today }.count == 2)
        run.cancel()
        await run.value
    }

    @Test("Each account keeps its own pinned groups")
    func pinned() throws {
        let name = "atlas.test.\(UUID())", defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func group(_ name: String) -> TemplateGroup { TemplateGroup(id: UUID(), user_id: UUID(), name: name, created_at: "", updated_at: "") }
        let push = group("Push"), pull = group("Pull"), other = group("Other")
        let first = PinnedTemplateGroups(account: UUID(), defaults: defaults), second = PinnedTemplateGroups(account: UUID(), defaults: defaults)
        // Pins from the earlier version, one of them from another account and one twice.
        defaults.set([pull.id, UUID(), push.id, pull.id].map(\.uuidString), forKey: "home.templateGroupIds")
        #expect(first.pinned(among: [push, pull]) == [pull, push])
        #expect(second.pinned(among: [other]).isEmpty)
        first.pin([push])
        second.pin([other])
        #expect(first.pinned(among: [push, pull]) == [push] && second.pinned(among: [other]) == [other])
        first.pin([])
        #expect(first.pinned(among: [push, pull]).isEmpty, "Nothing pinned must not bring the old pins back")
        PinnedTemplateGroups.remove(for: second.account, defaults: defaults)
        #expect(!defaults.dictionaryRepresentation().values.contains { ($0 as? [String])?.contains(other.id.atlasId) == true })
    }
}
