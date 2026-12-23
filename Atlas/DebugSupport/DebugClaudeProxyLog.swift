#if DEBUG
import Foundation

struct DebugClaudeProxyLog: Identifiable, Sendable {
    let id: UUID
    let timestamp: Date
    let statusCode: Int
    let duration: TimeInterval
    let usedUserJWT: Bool
    let requestBody: String
    let responseBody: String
}
#endif
