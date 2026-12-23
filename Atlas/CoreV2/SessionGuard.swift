import Foundation
import Supabase

/// The Supabase client sends the public key when it can't refresh an expired session. The row policies then
/// answer with no rows, so a failed refresh looks like an account without data. This turns that request into
/// an error for as long as an account is saved. Requests before sign-in pass.
class SessionGuard: URLProtocol {
    class var publicKey: String { Config.supabaseAnonKey }
    class var account: UUID? { SupabaseService.shared.client.auth.currentUser?.id }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.path.hasPrefix("/rest/v1/") == true
            && request.value(forHTTPHeaderField: "Authorization") == "Bearer " + publicKey
            && account != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.userAuthenticationRequired)) }
    override func stopLoading() {}

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.protocolClasses = [Self.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }
}
