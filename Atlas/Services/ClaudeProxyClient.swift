import Foundation
import Supabase

/// The models Atlas asks, in one place.
enum ClaudeModel {
    /// Writes advice and reads workouts.
    static let coach = "claude-sonnet-5-6"
    /// Estimates meals.
    static let quick = "claude-haiku-5-5"
}

/// How much a model thinks before it answers. Thinking counts toward `max_tokens`, so each limit has about 1,000 tokens of room for it.
struct ClaudeProxyOutput: Encodable, Sendable {
    let effort: String
    static let low = ClaudeProxyOutput(effort: "low")
}

struct ClaudeProxyMessage: Encodable, Sendable {
    let role: String
    let content: String
}

struct ClaudeProxyTextRequest: Encodable, Sendable {
    let model: String
    let max_tokens: Int
    var output_config = ClaudeProxyOutput.low
    let system: String
    let messages: [ClaudeProxyMessage]
}

struct ClaudeProxyResponse: Decodable, Sendable {
    let content: [ClaudeProxyContent]
    let stop_reason: String?

    /// Empty when the model declined, because a declined answer can stop in the middle of a sentence.
    var answer: String { stop_reason == "refusal" ? "" : content.compactMap(\.text).joined(separator: "\n") }
}

struct ClaudeProxyContent: Decodable, Sendable {
    let text: String?
}

struct ClaudeProxyImageSource: Encodable, Sendable {
    let type: String
    let media_type: String
    let data: String
}

struct ClaudeProxyVisionContentBlock: Encodable, Sendable {
    let type: String
    let text: String?
    let source: ClaudeProxyImageSource?
}

struct ClaudeProxyVisionMessage: Encodable, Sendable {
    let role: String
    let content: [ClaudeProxyVisionContentBlock]
}

struct ClaudeProxyVisionRequest: Encodable, Sendable {
    let model: String
    let max_tokens: Int
    var output_config = ClaudeProxyOutput.low
    let system: String
    let messages: [ClaudeProxyVisionMessage]
}

enum ClaudeProxyError: Error {
    case invalidEndpoint
    case invalidResponse
    case httpError(statusCode: Int, data: Data)

    /// The account used its AI requests for the day. Trying again helps only tomorrow.
    static func isDailyLimit(_ error: any Error) -> Bool {
        guard case ClaudeProxyError.httpError(429, let data) = error else { return false }
        return (try? JSONDecoder().decode(JSONValue.self, from: data))?["code"]?.text == "daily_limit"
    }

    /// Safe to log. A response body can repeat what the athlete wrote about a meal.
    static func summary(of error: any Error) -> String {
        switch error {
        case ClaudeProxyError.httpError(let status, _): "HTTP \(status)"
        case let error as URLError: "URLError \(error.code.rawValue)"
        default: String(describing: type(of: error))
        }
    }
}

extension ClaudeProxyError: CustomNSError {
    /// Reports the HTTP status, so a rate limit and an outage can be told apart.
    var errorCode: Int {
        switch self {
        case .invalidEndpoint: 1
        case .invalidResponse: 2
        case .httpError(let status, _): status
        }
    }
}

/// The single iOS gateway to the Supabase `claude-proxy` Edge Function.
/// It owns request encoding, Supabase auth headers, and the one-time 401 retry.
actor ClaudeProxyClient {
    typealias AccessTokenProvider = @Sendable () async -> String?
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    static let shared = ClaudeProxyClient()

    private let endpointURL: URL?
    private let anonKey: String
    private let accessTokenProvider: AccessTokenProvider
    private let refreshedToken: AccessTokenProvider?
    private let transport: Transport
    #if DEBUG
    private var debugLogs: [DebugClaudeProxyLog] = []
    private let maxDebugLogs = 20
    #endif

    private init() {
        let supabase = SupabaseService.shared.client
        endpointURL = URL(string: "\(Config.supabaseURL)/functions/v1/claude-proxy")
        anonKey = Config.supabaseAnonKey
        // The SDK refreshes an expired session here, so a valid one is reused.
        accessTokenProvider = { try? await supabase.auth.session.accessToken }
        refreshedToken = { try? await supabase.auth.refreshSession().accessToken }
        transport = { request in
            try await URLSession.shared.data(for: request)
        }
    }

    init(
        endpointURL: URL?,
        anonKey: String,
        accessTokenProvider: @escaping AccessTokenProvider,
        refreshedToken: AccessTokenProvider? = nil,
        transport: @escaping Transport
    ) {
        self.endpointURL = endpointURL
        self.anonKey = anonKey
        self.accessTokenProvider = accessTokenProvider
        self.refreshedToken = refreshedToken
        self.transport = transport
    }

    func invoke(_ request: ClaudeProxyTextRequest) async throws -> Data {
        try await invoke(body: request)
    }

    func invoke(_ request: ClaudeProxyVisionRequest) async throws -> Data {
        try await invoke(body: request)
    }

    func invoke(_ request: AskRequest) async throws -> Data {
        try await invoke(body: request)
    }

    func invoke(_ request: LogRequest) async throws -> Data {
        try await invoke(body: request)
    }

    #if DEBUG
    func debugHistory() -> [DebugClaudeProxyLog] { debugLogs.reversed() }

    func clearDebugHistory() { debugLogs.removeAll() }
    #endif

    private func invoke<Body: Encodable & Sendable>(body: Body) async throws -> Data {
        guard let endpointURL else {
            throw ClaudeProxyError.invalidEndpoint
        }

        let accessToken = await accessTokenProvider()
        let (firstData, firstResponse) = try await send(
            body: body,
            to: endpointURL,
            accessToken: accessToken
        )

        if firstResponse.statusCode == 401, accessToken != nil {
            var newToken: String?
            if let refreshedToken {
                newToken = await refreshedToken()
                // The function requires a signed-in user, so there is nothing to retry with.
                guard newToken != nil else {
                    throw ClaudeProxyError.httpError(statusCode: 401, data: firstData)
                }
            }
            let (retryData, retryResponse) = try await send(
                body: body,
                to: endpointURL,
                accessToken: newToken
            )
            guard 200..<300 ~= retryResponse.statusCode else {
                throw ClaudeProxyError.httpError(
                    statusCode: retryResponse.statusCode,
                    data: retryData
                )
            }
            return retryData
        }

        guard 200..<300 ~= firstResponse.statusCode else {
            throw ClaudeProxyError.httpError(
                statusCode: firstResponse.statusCode,
                data: firstData
            )
        }
        return firstData
    }

    private func send<Body: Encodable>(
        body: Body,
        to endpointURL: URL,
        accessToken: String?
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        if let accessToken, accessToken.split(separator: ".").count == 3 {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }
        let encoder = JSONEncoder()
        // Swift orders the keys at random, and a new order would miss Anthropic's cache.
        encoder.outputFormatting = .sortedKeys
        request.httpBody = try encoder.encode(body)

        let startedAt = Date()
        let (data, response) = try await transport(request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw ClaudeProxyError.invalidResponse
        }
        #if DEBUG
        recordDebugLog(
            requestData: request.httpBody ?? Data(),
            responseData: data,
            statusCode: httpResponse.statusCode,
            duration: Date().timeIntervalSince(startedAt),
            usedUserJWT: accessToken != nil
        )
        #endif
        return (data, httpResponse)
    }

    #if DEBUG
    private func recordDebugLog(
        requestData: Data,
        responseData: Data,
        statusCode: Int,
        duration: TimeInterval,
        usedUserJWT: Bool
    ) {
        debugLogs.append(DebugClaudeProxyLog(
            id: UUID(),
            timestamp: Date(),
            statusCode: statusCode,
            duration: duration,
            usedUserJWT: usedUserJWT,
            requestBody: Self.sanitizedPreview(requestData, redactImageData: true),
            responseBody: Self.sanitizedPreview(responseData, redactImageData: false)
        ))
        if debugLogs.count > maxDebugLogs {
            debugLogs.removeFirst(debugLogs.count - maxDebugLogs)
        }
    }

    private static func sanitizedPreview(_ data: Data, redactImageData: Bool) -> String {
        let limit = 2_000
        guard var object = try? JSONSerialization.jsonObject(with: data) else {
            return String(decoding: data.prefix(limit), as: UTF8.self)
        }
        if redactImageData {
            object = redactImagePayload(in: object)
        }
        guard let sanitized = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]) else {
            return "[unavailable]"
        }
        let preview = String(decoding: sanitized.prefix(limit), as: UTF8.self)
        return sanitized.count > limit ? preview + "\n… [truncated]" : preview
    }

    private static func redactImagePayload(in object: Any) -> Any {
        if var dictionary = object as? [String: Any] {
            for (key, value) in dictionary {
                dictionary[key] = key == "data" ? "[REDACTED IMAGE DATA]" : redactImagePayload(in: value)
            }
            return dictionary
        }
        if let array = object as? [Any] {
            return array.map(redactImagePayload(in:))
        }
        return object
    }
    #endif
}
