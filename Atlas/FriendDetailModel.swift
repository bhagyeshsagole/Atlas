import Foundation
import Combine

final class FriendDetailModel: ObservableObject {
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?
    @Published var friendStats: FriendWorkoutStats?
    @Published var sessions: [FriendRecentSessionDTO] = []
    @Published var compare: FriendCompareDTO?

    private var service: FriendHistoryService?
    private let friendId: UUID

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
        guard let myUserId else {
            errorMessage = "Not signed in."
            return
        }
        guard let service else {
            errorMessage = "Not signed in."
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let fetchedSessions = service.fetchRecentSessions(friendId: friendId, limit: 5, windowDays: 28)
            async let fetchedCompare = service.fetchCompare(friendId: friendId, windowDays: 28)

            let (sessionsList, compareResult) = try await (fetchedSessions, fetchedCompare)

            sessions = sessionsList.sorted { $0.endedAt > $1.endedAt }
            compare = compareResult
            friendStats = service.computeStats(from: sessionsList.map { summary(from: $0) })

            #if DEBUG
            let firstEnded = sessions.first?.endedAt
            print("[FRIEND_DETAIL] recentSessions=\(sessionsList.count) firstEndedAt=\(String(describing: firstEnded))")
            if let compareResult {
                print("[FRIEND_DETAIL] compare loaded viewer_sessions=\(compareResult.viewerSessions) friend_sessions=\(compareResult.friendSessions)")
            }
            #endif
        } catch {
            #if DEBUG
            print("[FRIEND_DETAIL] refresh failed friendId=\(friendId) error=\(error)")
            #endif
            errorMessage = friendlyError(from: error)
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
