import Foundation
import Supabase

/// Supabase Edge Function client with shared Supabase instance, auth headers, and refresh-on-401.
enum EdgeFunctionClient {
    typealias Response = (Data, HTTPURLResponse)

    private static let projectRef = "nqaodudipodgtrnxcknv"
    private static let functionName = AIProxy.functionName

    #if DEBUG
    static var allowUnauthenticatedInDebug = false
    #endif

    private static var jsonDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func requireClient() throws -> SupabaseClient {
        guard let client = SupabaseService.shared else {
            throw OpenAIError(statusCode: nil, message: "Supabase client unavailable.")
        }
        return client
    }

    /// Builds an authorized Edge Function request with current access token + anon key.
    static func makeAuthorizedEdgeRequest(path: String, method: String, body: Data?) async throws -> URLRequest {
        let client = try requireClient()
        
        // Fetch access token asynchronously
        let accessToken = try await fetchAccessToken(client: client)
        guard !accessToken.isEmpty else {
            #if DEBUG
            print("[AI][EDGE][AUTH] No access token available")
            #endif
            throw OpenAIError(statusCode: 401, message: "Sign in required.")
        }
        
        return try buildRequest(path: path, method: method, body: body, accessToken: accessToken)
    }

    /// Fetch the current access token, refreshing if expired.
    private static func fetchAccessToken(client: SupabaseClient) async throws -> String {
        // Try to get current session (non-async) first
        if let session = client.auth.currentSession, !session.isExpired {
            #if DEBUG
            let tokenPrefix = String(session.accessToken.prefix(8))
            print("[AI][EDGE][AUTH] Using current session token prefix=\(tokenPrefix)... expiresAt=\(session.expiresAt)")
            #endif
            return session.accessToken
        }
        
        // Try to get session async (refresh if needed)
        let session = try await client.auth.session
        #if DEBUG
        let tokenPrefix = String(session.accessToken.prefix(8))
        print("[AI][EDGE][AUTH] Fetched session async token prefix=\(tokenPrefix)... expiresAt=\(session.expiresAt)")
        #endif
        return session.accessToken
    }

    private static func buildRequest(path: String, method: String, body: Data?, accessToken: String) throws -> URLRequest {
        guard let anonKey = SupabaseConfig.anonKey else {
            throw OpenAIError(statusCode: nil, message: "Supabase anon key missing.")
        }
        let base = URL(string: "https://\(projectRef).functions.supabase.co")!
        let url = base.appendingPathComponent(path)
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(anonKey, forHTTPHeaderField: "apikey")
        if let body {
            request.httpBody = body
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }
        #if DEBUG
        let tokenPrefix = String(accessToken.prefix(8))
        print("[AI][EDGE][REQ] Building request with token prefix=\(tokenPrefix)...")
        #endif
        return request
    }

    private static func send(
        path: String,
        method: String,
        body: Encodable?,
        requiresAuth: Bool
    ) async throws -> Response {
        var payloadData: Data?
        if let body {
            payloadData = try JSONEncoder().encode(AnyEncodable(body))
        }

        let request = try await makeAuthorizedEdgeRequest(path: path, method: method, body: payloadData)
        #if DEBUG
        let hasAuth = request.value(forHTTPHeaderField: "Authorization") != nil
        let tokenPrefix = hasAuth ? String(request.value(forHTTPHeaderField: "Authorization")?.prefix(20) ?? "") : "none"
        print("[AI][EDGE][REQ] url=\(request.url?.absoluteString ?? "nil") method=\(method) hasAuth=\(hasAuth) tokenPrefix=\(tokenPrefix)...")
        #endif
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = response as? HTTPURLResponse ?? HTTPURLResponse()
        #if DEBUG
        print("[AI][EDGE][RES] status=\(http.statusCode) host=\(request.url?.host ?? "nil")")
        #endif

        if http.statusCode == 401 && requiresAuth {
            throw OpenAIError(statusCode: 401, message: "Sign in required.")
        }
        if http.statusCode == 403 {
            throw OpenAIError(statusCode: 403, message: "Not authorized.")
        }
        if (200..<300).contains(http.statusCode) == false {
            throw OpenAIError(statusCode: http.statusCode, message: String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)")
        }
        return (data, http)
    }

    static func callChat(payload: Encodable) async throws -> Response {
        try await send(path: "\(functionName)/chat", method: "POST", body: payload, requiresAuth: true)
    }

    static func checkHealth() async throws -> Response {
        try await send(path: "\(functionName)/health", method: "GET", body: nil, requiresAuth: true)
    }

    #if DEBUG
    static func debugLogHealth() async {
        do {
            let (data, response) = try await checkHealth()
            let body = String(data: data, encoding: .utf8) ?? ""
            print("[AI][EDGE][HEALTH] status=\(response.statusCode) body=\(body)")
        } catch {
            print("[AI][EDGE][HEALTH][ERROR] \(error)")
        }
    }
    #endif
}

/// Type erasure for encoding arbitrary payloads.
private struct AnyEncodable: Encodable {
    private let encodeFunc: (Encoder) throws -> Void

    init(_ wrapped: Encodable) {
        self.encodeFunc = wrapped.encode
    }

    func encode(to encoder: Encoder) throws {
        try encodeFunc(encoder)
    }
}
