import Foundation
import Testing
@testable import Atlas

struct RecoveryRequestTests {
    private let endpoint = "unit-test-" + UUID().uuidString
    private let email = "set@atlas.invalid"

    @Test func survivesColdStartAndConsumesOnce() throws {
        let callback = try #require(URL(string: "atlas://auth-callback?code=test"))
        let initial = RecoveryRequest(endpoint: endpoint)
        defer { try? initial.clear() }
        try initial.remember(email: " SET@atlas.invalid ")
        let restored = RecoveryRequest(endpoint: endpoint)
        #expect(try restored.consumeAfterExchange(callback: callback, verifiedEmail: email))
        #expect(try !restored.consumeAfterExchange(callback: callback, verifiedEmail: email))
    }

    @Test func otherAccountOrMissingIdentityCannotOpenRecovery() throws {
        let callback = try #require(URL(string: "atlas://auth-callback?code=test"))
        let request = RecoveryRequest(endpoint: endpoint)
        defer { try? request.clear() }
        for account: String? in ["other@atlas.invalid", nil, " "] {
            try request.remember(email: email)
            #expect(try !request.consumeAfterExchange(callback: callback, verifiedEmail: account))
            #expect(try !request.consumeAfterExchange(callback: callback, verifiedEmail: email))
        }
    }

    @Test func rejectsUnrelatedRoutesAndAmbiguousCallbacks() throws {
        let request = RecoveryRequest(endpoint: endpoint)
        defer { try? request.clear() }
        for path in ["social?code=test", "auth-callback?type=recovery", "auth-callback?code=",
                     "auth-callback?code=a&code=b", "auth-callback?code=a&error=expired",
                     "auth-callback/other?code=a", "auth-callback:443?code=test"] {
            let callback = try #require(URL(string: "atlas://" + path))
            try request.remember(email: email)
            #expect(try !request.consumeAfterExchange(callback: callback, verifiedEmail: email))
        }
    }

    @Test func ordinarySignInAndNewerRequestsSupersedeOldRequests() throws {
        let callback = try #require(URL(string: "atlas://auth-callback?code=test"))
        let request = RecoveryRequest(endpoint: endpoint)
        defer { try? request.clear() }
        try request.remember(email: email)
        try request.clear()
        #expect(try !request.consumeAfterExchange(callback: callback, verifiedEmail: email))
        try request.remember(email: email)
        try request.remember(email: "other@atlas.invalid")
        #expect(try !request.consumeAfterExchange(callback: callback, verifiedEmail: email))
    }
}
