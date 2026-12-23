import Foundation
import Testing
@testable import Atlas

struct ConfigurationTests {
    @Test func rejectsUnresolvedBuildSettings() {
        for value: String? in [nil, "", "  \n", "$(UNSET)", "PASTE_VALUE", "https://$(PROJECT)"] {
            #expect(Config.resolved(value) == nil)
        }
        #expect(Config.resolved("  configured\n") == "configured")
    }

    @Test func testEnvironmentIsIsolated() throws {
        let url = try #require(URL(string: Config.supabaseURL))
        #expect(url.scheme != nil)
        #expect(url.host != nil)
        #expect(!Config.supabaseAnonKey.isEmpty)
        if url.host == "127.0.0.1" {
            #expect(URL(string: Config.coachAPIURL)?.host == "127.0.0.1")
        }
        #expect(Config.supabaseRedirectURL == "atlas://auth-callback")
    }
}
