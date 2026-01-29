import Foundation
import Combine
import Supabase

@MainActor
final class FriendsStore: ObservableObject {
    @Published var friends: [AtlasFriend] = []
    @Published var incomingRequests: [AtlasFriendRequest] = []
    @Published var outgoingRequests: [AtlasFriendRequest] = []
    @Published var leaderboard: [LeaderboardEntry] = []
    @Published var leaderboardMode: LeaderboardMode = .volume
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var uiError: String?
    @Published var lastErrorMessage: String?
    @Published var successMessage: String?
    @Published var refreshToken = UUID()
    @Published var leaderboardError: String?

    private let authStore: AuthStore
    private weak var syncService: SyncService?
    private var didStartForUser: UUID?
    private var isRefreshing = false
    private var isSending = false
    private var isResponding = false
    private var isRemoving = false

    init(authStore: AuthStore) {
        self.authStore = authStore
    }

    func configureSyncService(_ service: SyncService?) {
        self.syncService = service
    }

    func startIfNeeded() async {
        guard let (_, userId) = resolveServiceAndUser(action: "start") else { return }
        if didStartForUser != userId {
            didStartForUser = userId
            await refreshAll()
        }
    }

    func refreshAll() async {
        guard let (service, userId) = resolveServiceAndUser(action: "refresh") else { return }
        guard isRefreshing == false else { return }
        isRefreshing = true
        didStartForUser = userId
        updateLoadingState()
        #if DEBUG
        print("[FRIENDS][STORE] BEFORE friends=\(friends.count) incoming=\(incomingRequests.count) outgoing=\(outgoingRequests.count) leaderboard=\(leaderboard.count)")
        #endif
        log("refresh start user=\(userId) mode=\(leaderboardMode.rawValue)")
        var refreshWarnings: [String] = []

        // Ensure isRefreshing is always reset
        defer {
            isRefreshing = false
            updateLoadingState()
            let warningText = refreshWarnings.isEmpty ? "ok" : "warnings=\(refreshWarnings.joined(separator: ","))"
            #if DEBUG
            print("[FRIENDS][STORE] FINAL friends=\(friends.count) incoming=\(incomingRequests.count) outgoing=\(outgoingRequests.count) leaderboard=\(leaderboard.count) isLoading=\(isLoading)")
            #endif
            log("refresh end user=\(userId) mode=\(leaderboardMode.rawValue) \(warningText)")
        }

        // Friends first (critical) - commit immediately, never clear on failure
        do {
            let newFriends = try await service.fetchFriends(for: userId)
            friends = newFriends
            errorMessage = nil
            uiError = nil
            lastErrorMessage = nil
            refreshToken = UUID()
            let firstFriend = newFriends.first?.id ?? "none"
            let firstUsername = newFriends.first?.username ?? "nil"
            #if DEBUG
            print("[FRIENDS][STORE] AFTER_FRIENDS friends=\(newFriends.count) first=\(firstFriend) username=\(firstUsername)")
            #endif
            log("[FRIENDS] summaries rows=\(newFriends.count) first=\(firstFriend)")
        } catch {
            refreshWarnings.append("friends")
            handle(error)
            #if DEBUG
            print("[FRIENDS][STORE] FRIENDS_FAILED error=\(error.localizedDescription) keepingExisting=\(friends.count)")
            #endif
            log("[FRIENDS][WARN] summaries failed: \(error.localizedDescription)")
            // Do NOT clear friends - keep existing data
        }

        // Requests (incoming/outgoing) - non-blocking
        do {
            async let incomingTask = service.fetchIncomingRequests(for: userId)
            async let outgoingTask = service.fetchOutgoingRequests(for: userId)
            let (newIncoming, newOutgoing) = try await (incomingTask, outgoingTask)
            incomingRequests = newIncoming
            outgoingRequests = newOutgoing
            let firstIncoming = newIncoming.first?.id ?? "none"
            let firstOutgoing = newOutgoing.first?.id ?? "none"
            log("[FRIENDS] requests pending_to_me=\(newIncoming.count) pending_from_me=\(newOutgoing.count) first_in=\(firstIncoming) first_out=\(firstOutgoing)")
        } catch {
            refreshWarnings.append("requests")
            log("[FRIENDS][WARN] requests failed: \(error.localizedDescription)")
            // Do NOT clear requests - keep existing data
        }

        // Leaderboard (non-critical) - non-blocking
        do {
            let newLeaderboard = try await service.fetchLeaderboard(mode: leaderboardMode, windowDays: 7, myUserId: userId)
            leaderboard = newLeaderboard
            leaderboardError = nil
            logLeaderboard(from: newLeaderboard)
            log("[FRIENDS] leaderboard mode=\(leaderboardMode.rawValue) rows=\(newLeaderboard.count)")
        } catch {
            refreshWarnings.append("leaderboard")
            leaderboardError = "Leaderboards unavailable."
            log("[FRIENDS][WARN] leaderboard failed: \(error.localizedDescription)")
            // Do NOT clear leaderboard - keep existing data
        }
    }

    func refreshLeaderboard() async {
        guard let (service, userId) = resolveServiceAndUser(action: "refreshLeaderboard") else { return }
        do {
            let lb = try await service.fetchLeaderboard(mode: leaderboardMode, windowDays: 7, myUserId: userId)
            await MainActor.run {
                leaderboard = lb
                leaderboardError = nil
            }
            logLeaderboard(from: lb)
        } catch {
            await MainActor.run {
                leaderboardError = "Leaderboards unavailable."
            }
            log("[FRIENDS][WARN] leaderboard refresh failed: \(error.localizedDescription)")
            handle(error)
        }
    }

    func sendRequest(username: String) async {
        guard isSending == false else { return }
        guard let (service, userId) = resolveServiceAndUser(action: "send") else { return }
        isSending = true
        await MainActor.run {
            errorMessage = nil
            uiError = nil
            lastErrorMessage = nil
            successMessage = nil
        }
        updateLoadingState()
        defer {
            isSending = false
            updateLoadingState()
        }
        do {
            try await service.sendFriendRequest(input: username)
            log("send success user=\(userId) username=\(username)")
            await refreshAll()
            await showSuccess("Friend request sent.")
        } catch {
            handle(error)
            syncService?.enqueueFriendRequest(input: username)
            log("send failed user=\(userId) username=\(username) error=\(error.localizedDescription)")
        }
    }

    func accept(requestIdString: String) async {
        guard let requestId = UUID(uuidString: requestIdString) else {
            lastErrorMessage = "Invalid request id."
            return
        }
        guard isResponding == false else { return }
        guard let (service, userId) = resolveServiceAndUser(action: "accept") else { return }
        isResponding = true
        await MainActor.run {
            errorMessage = nil
            uiError = nil
            lastErrorMessage = nil
            successMessage = nil
        }
        updateLoadingState()
        defer {
            isResponding = false
            updateLoadingState()
        }
        do {
            try await service.acceptRequest(requestId: requestId)
            await refreshAll()
            await showSuccess("Request accepted.")
            log("accept success user=\(userId) requestId=\(requestId)")
        } catch {
            handle(error)
            syncService?.enqueueFriendAccept(requestId: requestId)
            log("accept failed user=\(userId) requestId=\(requestId) error=\(error.localizedDescription)")
        }
    }

    func decline(requestIdString: String) async {
        guard let requestId = UUID(uuidString: requestIdString) else {
            lastErrorMessage = "Invalid request id."
            return
        }
        guard isResponding == false else { return }
        guard let (service, userId) = resolveServiceAndUser(action: "decline") else { return }
        isResponding = true
        await MainActor.run {
            errorMessage = nil
            uiError = nil
            lastErrorMessage = nil
            successMessage = nil
        }
        updateLoadingState()
        defer {
            isResponding = false
            updateLoadingState()
        }
        do {
            try await service.declineRequest(requestId: requestId)
            await refreshAll()
            await showSuccess("Request declined.")
            log("decline success user=\(userId) requestId=\(requestId)")
        } catch {
            handle(error)
            log("decline failed user=\(userId) requestId=\(requestId) error=\(error.localizedDescription)")
        }
    }

    func remove(friendIdString: String) async -> Bool {
        guard let friendId = UUID(uuidString: friendIdString) else {
            lastErrorMessage = "Invalid friend id."
            return false
        }
        guard isRemoving == false else { return false }
        guard let (service, userId) = resolveServiceAndUser(action: "remove") else { return false }
        isRemoving = true
        await MainActor.run {
            errorMessage = nil
            uiError = nil
            lastErrorMessage = nil
            successMessage = nil
        }
        updateLoadingState()
        defer {
            isRemoving = false
            updateLoadingState()
        }
        do {
            try await service.removeFriend(friendId: friendId)
            await refreshAll()
            await showSuccess("Friend removed.")
            log("remove success user=\(userId) friendId=\(friendId)")
            return true
        } catch {
            handle(error)
            syncService?.enqueueFriendRemove(friendId: friendId)
            log("remove failed user=\(userId) friendId=\(friendId) error=\(error.localizedDescription)")
            return false
        }
    }

    private func currentUserId() -> UUID? {
        if let id = authStore.currentUserId { return id }
        guard let idString = authStore.userId, let id = UUID(uuidString: idString) else { return nil }
        return id
    }

    func leaderboardEntries() -> [AtlasFriend] {
        #if DEBUG
        print("[LEADERBOARD] leaderboardEntries() called friendsCount=\(friends.count)")
        #endif
        return leaderboardEntries(from: friends)
    }

    func sortedLeaderboard() -> [LeaderboardEntry] {
        leaderboard.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            return lhs.value > rhs.value
        }
    }

    private func resolveServiceAndUser(action: String) -> (FriendsService, UUID)? {
        guard authStore.isReadyForFriends else {
            let message = "Sign in to use Friends."
            uiError = message
            lastErrorMessage = message
            resetIfLoggedOut()
            log("\(action) blocked (auth not ready)")
            return nil
        }
        guard let client = authStore.supabaseClient else {
            let message = "Supabase not configured."
            uiError = message
            lastErrorMessage = message
            log("\(action) blocked (missing client)")
            return nil
        }
        guard let userId = authStore.currentUserId ?? currentUserId() else {
            let message = "Sign in to use Friends."
            uiError = message
            lastErrorMessage = message
            resetIfLoggedOut()
            log("\(action) blocked (missing user)")
            return nil
        }
        return (FriendsService(client: client), userId)
    }

    private func resetIfLoggedOut() {
        if didStartForUser != nil {
            friends = []
            incomingRequests = []
            outgoingRequests = []
            errorMessage = nil
            uiError = nil
        }
        didStartForUser = nil
    }

    private func log(_ message: String) {
        #if DEBUG
        print("[FRIENDS] \(message)")
        #endif
    }

    private func leaderboardEntries(from list: [AtlasFriend]) -> [AtlasFriend] {
        var seen: Set<String> = []
        var unique: [AtlasFriend] = []
        for friend in list where seen.insert(friend.id).inserted {
            unique.append(friend)
        }

        return unique.sorted { lhs, rhs in
            let lhsCount = lhs.workouts7d ?? 0
            let rhsCount = rhs.workouts7d ?? 0
            if lhsCount != rhsCount { return lhsCount > rhsCount }

            switch (lhs.lastWorkoutAt, rhs.lastWorkoutAt) {
            case let (l?, r?):
                if l != r { return l > r }
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                break
            }

            let lhsName = (lhs.username ?? lhs.id).lowercased()
            let rhsName = (rhs.username ?? rhs.id).lowercased()
            return lhsName < rhsName
        }
    }

    private func logLeaderboard(from list: [LeaderboardEntry]) {
        #if DEBUG
        let firstId = list.first?.id ?? "none"
        let firstValue = list.first?.value ?? 0
        print("[LEADERBOARD] rows=\(list.count) first=\(firstId) value=\(firstValue) mode=\(leaderboardMode.rawValue)")
        #endif
    }

    private func handle(_ error: Error) {
        let friendly = friendlyMessage(for: error)
        errorMessage = friendly
        lastErrorMessage = friendly
        #if DEBUG
        print("[FRIENDS][ERROR] \(error)")
        #endif
    }

    private func friendlyMessage(for error: Error) -> String {
        if let err = error as? FriendsServiceError {
            switch err {
            case .invalidUsername: return "Enter a valid username."
            case .invalidEmail: return "Enter a valid email."
            case .profileNotFound: return "No user found for that username."
            case .cannotFriendSelf: return "You cannot send a request to yourself."
            case .duplicateRequest, .alreadyFriends: return "Request already sent."
            case .unauthorized: return "Not authorized."
            case .backend(let message): return message
            }
        }
        let message = error.localizedDescription.lowercased()
        if message.contains("correct format") || message.contains("couldn’t be read") || message.contains("couldn't be read") {
            return "Friend request sent."
        }
        return "Something went wrong."
    }

    private func updateLoadingState() {
        isLoading = isRefreshing || isSending || isResponding || isRemoving
    }

    @MainActor
    private func showSuccess(_ text: String) async {
        successMessage = text
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if successMessage == text {
            successMessage = nil
        }
    }
}
