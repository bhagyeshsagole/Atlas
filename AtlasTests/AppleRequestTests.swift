import AuthenticationServices
import CryptoKit
import Testing
@testable import Atlas

@MainActor
struct AppleRequestTests {
    @Test func bindsNativeRequestToSingleExchange() throws {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        var attempt = AppleAttempt()
        attempt.prepare(request)
        #expect(request.requestedScopes == [.fullName, .email])
        let state = try #require(request.state)
        var name = PersonNameComponents()
        name.givenName = " Test "
        name.familyName = " Athlete "
        let token = Data("fixture".utf8)
        let response = attempt.consume(state: state, token: token, name: name)
        let exchange = try #require(response)
        let digest = SHA256.hash(data: Data(exchange.nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(request.nonce == digest)
        #expect(exchange.displayName == "Test Athlete")
        #expect(exchange.token == "fixture")
        let replay = attempt.consume(state: state, token: token, name: name)
        #expect(replay == nil)
    }

    @Test func rejectsOtherRequestsAndInvalidTokens() {
        let provider = ASAuthorizationAppleIDProvider()
        var attempt = AppleAttempt()
        let old = provider.createRequest()
        let current = provider.createRequest()
        attempt.prepare(old)
        attempt.prepare(current)
        #expect(old.state != current.state)
        #expect(old.nonce != current.nonce)
        let different = attempt.consume(state: old.state, token: Data("fixture".utf8), name: nil)
        #expect(different == nil)
        for invalid: Data? in [nil, Data(), Data([0xff])] {
            attempt.prepare(current)
            let result = attempt.consume(state: current.state, token: invalid, name: nil)
            #expect(result == nil)
        }
    }

    @Test func permitsReturningUserWithoutName() throws {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        var attempt = AppleAttempt()
        attempt.prepare(request)
        let response = attempt.consume(state: request.state, token: Data("fixture".utf8), name: nil)
        let result = try #require(response)
        #expect(result.displayName == nil)
    }

    @Test func cancellationDiscardsChallengeAndKeepsBothChoicesAvailable() {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        var attempt = AppleAttempt()
        attempt.prepare(request)
        attempt.cancel()
        let stale = attempt.consume(state: request.state, token: Data("fixture".utf8), name: nil)
        #expect(stale == nil)
        #expect(AppleAttempt.failureMessage(ASAuthorizationError(.canceled)) == nil)
        #expect(AppleAttempt.failureMessage(ASAuthorizationError(.failed)) != nil)
    }
}
