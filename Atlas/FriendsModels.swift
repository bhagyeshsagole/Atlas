import Foundation

struct AtlasFriend: Identifiable, Hashable {
    let id: String
    let username: String?
    let lastWorkoutAt: Date?
    let workouts7d: Int?
}

struct AtlasFriendRequest: Identifiable, Hashable {
    let id: String
    let fromUser: String
    let toUser: String
    let fromEmail: String?
    let toEmail: String?
    let fromUsername: String?
    let toUsername: String?
    let status: String
    let createdAt: Date?
}

// MARK: - Leaderboard Entry

struct LeaderboardEntry: Identifiable, Hashable {
    let id: String
    let username: String?
    let value: Double
    let rank: Int
    let isMe: Bool

    init(
        id: String,
        username: String?,
        value: Double = 0,
        rank: Int = 0,
        isMe: Bool = false
    ) {
        self.id = id
        self.username = username
        self.value = value
        self.rank = rank
        self.isMe = isMe
    }
}

enum LeaderboardMode: String, CaseIterable {
    case volume = "Volume"
    case sessions = "Sessions"
    case streak = "Streak"
}
