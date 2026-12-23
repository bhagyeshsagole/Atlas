import Foundation
import Security
import Supabase

/// `AuthLocalStorage` for the Supabase session, using
/// `.afterFirstUnlockThisDeviceOnly` instead of the SDK's default
/// `.afterFirstUnlock`, so the session token can't ride into iCloud
/// Keychain backups — it stays on this device only.
struct SecureSessionStorage: AuthLocalStorage {
    private let service: String

    init(service: String = "supabase.gotrue.swift") {
        self.service = service
    }

    func store(key: String, value: Data) throws {
        let query = baseQuery(for: key)
        let fields: [String: Any] = [
            kSecValueData as String: value,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        // Never delete the last good refresh token before its replacement is durable.
        var status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
        if status == errSecItemNotFound {
            let item = query.merging(fields) { _, new in new }
            status = SecItemAdd(item as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(query as CFDictionary, fields as CFDictionary)
            }
        }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
    }

    func retrieve(key: String) throws -> Data? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw KeychainError(status: status)
        }
        return result as? Data
    }

    func remove(key: String) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }

    private func baseQuery(for key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    struct KeychainError: Error {
        let status: OSStatus
    }
}
