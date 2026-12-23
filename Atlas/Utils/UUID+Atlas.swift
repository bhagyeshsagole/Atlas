import Foundation

extension UUID {
    /// Canonical lowercase UUID string used for all user-scoped Supabase filters/inserts.
    var atlasId: String { uuidString.lowercased() }
}
