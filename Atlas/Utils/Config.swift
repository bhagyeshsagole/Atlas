import Foundation

// MARK: - Atlas App Configuration
// Values are injected at build time via Secrets.xcconfig → Info.plist.
// Never hardcode secrets here.

enum Config {

    // The app build validates these required settings. Never fall back to another project.
    static let supabaseURL = requiredValue("SUPABASE_URL")
    static let supabaseAnonKey = requiredValue("SUPABASE_ANON_KEY")
    static let supabaseRedirectURL: String = "atlas://auth-callback"

    // AtlasCoach web API. Override per-build with COACH_API_URL; the fallback is
    // the deployed production host so release builds reach the notify-* endpoints
    // even when the build var is unset (localhost would silently break friend
    // push triggers in production).
    static let coachAPIURL: String = value(for: "COACH_API_URL", fallback: "https://bhagyeshsagole.com")

    // MARK: - Legal
    // Public pages served by the portfolio site under /atlas
    // (Portfolio/src/app/gallery/atlas/*). AASA stays at the domain root.
    static let privacyPolicyURL = "https://bhagyeshsagole.com/atlas/privacy"
    static let termsOfServiceURL = "https://bhagyeshsagole.com/atlas/terms"
    static let supportURL = "https://bhagyeshsagole.com/atlas/support"

    static func resolved(_ raw: String?) -> String? {
        let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !value.isEmpty, !value.hasPrefix("PASTE_"), !value.contains("$(") else { return nil }
        return value
    }

    private static func requiredValue(_ key: String) -> String {
        resolved(Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? ""
    }

    private static func value(for key: String, fallback: String) -> String {
        resolved(Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? fallback
    }
}
