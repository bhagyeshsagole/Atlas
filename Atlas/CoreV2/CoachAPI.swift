import Foundation

/// Asks the coach website to alert a friend. The request or share is already saved, so a failure only costs the alert.
struct CoachAPI: Sendable {
    enum Alert: Equatable, Sendable {
        case friendRequest
        case share(String)

        var path: String {
            switch self {
            case .friendRequest: "/api/notify-friend-request"
            case .share: "/api/notify-share"
            }
        }
    }

    private struct Body: Encodable {
        let toUserId: String
        let fromUsername: String
        let shareType: String?
    }

    var base = Config.coachAPIURL
    var session = URLSession.shared

    func request(_ alert: Alert, to recipient: String, from username: String, token: String) -> URLRequest? {
        guard let url = URL(string: base + alert.path), url.host != nil, !token.isEmpty else { return nil }
        var type: String?
        if case .share(let value) = alert { type = value }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try? JSONEncoder().encode(Body(toUserId: recipient, fromUsername: username, shareType: type))
        return request
    }

    @discardableResult
    func send(_ alert: Alert, to recipient: String, from username: String, token: String) async -> Bool {
        guard let request = request(alert, to: recipient, from: username, token: token),
              let (_, response) = try? await session.data(for: request) else { return false }
        return (response as? HTTPURLResponse)?.statusCode == 200
    }
}
