import Foundation
import SwiftUI
import Combine
import Supabase

struct BootProgress: Equatable {
    let sessions: Int?
    let sets: Int?
    let notes: Int?
}

enum BootState: Equatable {
    case idle
    case syncing(profile: Bool, hydration: Bool, progress: BootProgress?)
    case ready
    case error(message: String)
}

@MainActor
final class AppBootCoordinator: ObservableObject {
    @Published var bootState: BootState = .idle

    private weak var authStore: AuthStore?
    private weak var syncService: SyncService?
    private weak var friendsStore: FriendsStore?
    private weak var historyStore: HistoryStore?

    private var bootTask: Task<Void, Never>?
    private var lastUserId: UUID?

    init(authStore: AuthStore, syncService: SyncService, friendsStore: FriendsStore, historyStore: HistoryStore) {
        self.authStore = authStore
        self.syncService = syncService
        self.friendsStore = friendsStore
        self.historyStore = historyStore
        self.lastUserId = authStore.currentUserId
    }

    func update(authStore: AuthStore, syncService: SyncService, friendsStore: FriendsStore, historyStore: HistoryStore) {
        self.authStore = authStore
        self.syncService = syncService
        self.friendsStore = friendsStore
        self.historyStore = historyStore
    }

    func startBackgroundBootIfNeeded(reason: String = "manual") {
        guard let authStore else { return }
        guard authStore.isAuthenticated else {
            bootState = .idle
            return
        }

        // Avoid duplicate runs
        if case .syncing = bootState { return }

        let currentUser = authStore.currentUserId
        let userChanged = currentUser != lastUserId
        lastUserId = currentUser

        bootTask?.cancel()
        bootState = .syncing(profile: true, hydration: true, progress: nil)
        #if DEBUG
        print("[BOOT] background boot start reason=\(reason) user=\(currentUser?.uuidString ?? "nil")")
        #endif

        bootTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.runBoot(userChanged: userChanged)
        }
    }

    private func runBoot(userChanged: Bool) async {
        guard let authStore, let syncService else { return }
        async let profile: Void = authStore.refreshProfile()
        async let hydration: Void = syncService.hydrateOnLogin(userChanged: userChanged)
        async let friends: Void = friendsStore?.refreshAll() ?? ()

        _ = await (profile, hydration, friends)

        historyStore?.notifyDataChanged()

        let profileOK = authStore.lastProfileRefreshSucceeded
        await MainActor.run {
            if profileOK {
                bootState = .ready
                #if DEBUG
                print("[BOOT] background boot ready")
                #endif
            } else {
                bootState = .error(message: "Profile refresh incomplete. Pull to retry.")
                #if DEBUG
                print("[BOOT][WARN] profile refresh incomplete; showing error banner")
                #endif
            }
        }
    }
}
