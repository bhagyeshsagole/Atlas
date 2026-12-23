import OSLog
import Foundation
import Supabase

// MARK: - SupabaseService
// Singleton that owns the Supabase client for the entire app.
// Access via SupabaseService.shared.client everywhere.

final class SupabaseService: Sendable {

    static let shared = SupabaseService()

    let client: SupabaseClient

    /// Single source of truth for the authenticated user id used in Supabase filters/inserts.
    var currentUserId: String {
        Cloud.identifier(client.auth.currentUser?.id)
    }

    private init() {
        client = Cloud.makeClient()
    }

    func logUserScopedQuery(table: String, userId: String) {
        AppLogger.auth.debug("[Query] Fetching with user_id: \(userId, privacy: .private(mask: .hash)) [table=\(table, privacy: .public)]")
    }
}

extension SupabaseClient {
    /// A response that arrives after a sign-out or an account switch must not be shown.
    func isSignedIn(as account: UUID) -> Bool { auth.currentUser?.id == account }
    func isSignedIn(as account: String) -> Bool { auth.currentUser?.id.atlasId == account.lowercased() }
}
