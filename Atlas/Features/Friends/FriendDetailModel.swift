import Foundation
import Combine

final class FriendDetailModel: ObservableObject {
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var friendStats: FriendWorkoutStats?
    @Published var sessions: [FriendRecentSessionDTO] = []
    @Published var compare: FriendCompareDTO?
    @Published var compareError: String?
    @Published var loadState: LoadState = .idle
    @Published var compareState: LoadState = .idle

    private var service: FriendHistoryService?
    private let friendId: UUID

    enum LoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    init(friendId: UUID, service: FriendHistoryService? = nil) {
        self.friendId = friendId
        self.service = service
    }

    func setService(_ service: FriendHistoryService?) {
        self.service = service
    }

    func refresh(myUserId: UUID?) async {
        #if DEBUG
        print("[FRIEND_DETAIL] refresh friendId=\(friendId)")
        #endif
        guard let _ = myUserId else {
            errorMessage = "Not signed in."
            return
        }
        guard let service else {
            errorMessage = "Not signed in."
            return
        }
        isLoading = true
        loadState = .loading
        compareState = .loading
        errorMessage = nil
        compareError = nil
        defer { isLoading = false }

        do {
            let fetchedSessions = try await service.fetchRecentSessions(friendId: friendId, limit: 5, windowDays: 28)
            sessions = fetchedSessions.sorted { $0.endedAt > $1.endedAt }
            friendStats = service.computeStats(from: fetchedSessions.map { summary(from: $0) })
            loadState = .loaded

            do {
                compare = try await service.fetchCompare(friendId: friendId, windowDays: 28)
                compareState = .loaded
                compareError = nil
            } catch {
                compare = nil
                compareState = .failed(friendlyError(from: error))
                compareError = friendlyError(from: error)
            }

            #if DEBUG
            let firstEnded = sessions.first?.endedAt
            print("[FRIEND_DETAIL] recentSessions=\(fetchedSessions.count) firstEndedAt=\(String(describing: firstEnded))")
            if let compare {
                print("[FRIEND_DETAIL] compare loaded viewer_sessions=\(compare.viewerSessions) friend_sessions=\(compare.friendSessions)")
            } else if let compareError {
                print("[FRIEND_DETAIL] compare failed error=\(compareError)")
            }
            #endif
        } catch {
            #if DEBUG
            print("[FRIEND_DETAIL] refresh failed friendId=\(friendId) error=\(error)")
            #endif
            let friendly = friendlyError(from: error)
            errorMessage = friendly
            loadState = .failed(friendly)
            compareState = .failed(friendly)
        }
    }

    private func friendlyError(from error: Error) -> String {
        let lower = error.localizedDescription.lowercased()
        if lower.contains("not friends") || lower.contains("not authorized") {
            return "You can’t view this user’s workouts."
        }
        return "Couldn’t load workouts. Pull to refresh."
    }

    private func summary(from dto: FriendRecentSessionDTO) -> FriendWorkoutSessionSummary {
        FriendWorkoutSessionSummary(
            id: dto.sessionId,
            routineTitle: dto.routineTitle,
            startedAt: nil,
            endedAt: dto.endedAt,
            totalSets: dto.totalSets,
            totalReps: dto.totalReps,
            volumeKg: dto.volumeKg
        )
    }
}
