import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("F-019…F-026 what runs behind the tabs", .serialized)
struct AppShellTests {
    private final class Count { var starts: [UUID] = [], refreshes = 0 }

    private func shell(_ count: Count = Count(), account: UUID = UUID()) -> AppShell {
        AppShell(account: account, work: .init(start: { count.starts.append($0) }, refresh: { _ in count.refreshes += 1 }))
    }

    @Test("A visited tab stays, and the others wait for their first visit")
    func visited() {
        let shell = self.shell()
        #expect(shell.tab == .home && shell.visited == [.home])
        shell.tab = .stats
        shell.tab = .home
        #expect(shell.visited == [.home, .stats])
        #expect(AppShell.Tab.allCases.map(\.rawValue) == [0, 1, 2, 3, 4], "Links and widgets hold these numbers")
    }

    @Test("Each request opens its tab or sheet once", arguments: [
        (AppDeepLinkRouter.Action.openTab(4), AppShell.Tab.stats, nil),
        (.openTab(9), .nutrition, nil),
        (.openProfile, .nutrition, AppShell.Sheet.profile),
        (.startWorkout(type: "run"), .nutrition, .startWorkout(type: "run")),
        (.openHistory(type: "lift"), .history, nil),
        (.search(term: "bench"), .history, nil),
        (.logMeal, .home, .logMeal),
        (.logMealPhoto, .home, .logMeal)
    ] as [(AppDeepLinkRouter.Action, AppShell.Tab, AppShell.Sheet?)])
    func follow(action: AppDeepLinkRouter.Action, tab: AppShell.Tab, sheet: AppShell.Sheet?) {
        let shell = self.shell(), router = AppDeepLinkRouter(), history = HistoryRouter.shared
        defer { history.pendingFilterType = nil }
        shell.tab = .nutrition
        router.pendingAction = action
        shell.follow(router, history)
        #expect(shell.tab == tab && shell.sheet == sheet && router.pendingAction == nil)
        if case .search(let term) = action { #expect(router.pendingSearchTerm == term) }
        if case .openHistory(let type) = action { #expect(history.pendingFilterType == type) }
        shell.sheet = nil
        shell.follow(router, history)
        #expect(shell.sheet == nil)
    }

    @Test("Stats can open History")
    func history() {
        let shell = self.shell(), history = HistoryRouter.shared
        defer { history.pendingFilterType = nil }
        history.openHistory(type: "run")
        shell.follow(AppDeepLinkRouter(), history)
        #expect(shell.tab == .history && history.requestedTab == nil && history.pendingFilterType == "run")
    }

    @Test("A launch reads once, and coming back reads again after 15 seconds")
    func refresh() async throws {
        let account = UUID(), count = Count(), shell = self.shell(count, account: account)
        let run = Task { await shell.run() }
        while count.starts.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(count.starts == [account])
        await shell.becameActive()
        #expect(count.refreshes == 0)
        await shell.becameActive(now: .now.addingTimeInterval(20))
        await shell.becameActive(now: .now.addingTimeInterval(25))
        #expect(count.refreshes == 1)
        run.cancel()
        await run.value
        #expect(count.starts.count == 1)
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
