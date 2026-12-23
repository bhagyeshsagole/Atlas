import Foundation

/// On-disk JSON cache for health/fitness data that shouldn't sit in a
/// plaintext UserDefaults plist (workout snapshots, saved-video cache).
/// Files are written with `.completeFileProtection`, so they're unreadable
/// while the device is locked.
///
/// Only use this for data read/written from foreground app code — a
/// `.complete`-protected file throws `NSFileReadNoPermissionError` if a
/// background task tries to read it before the user unlocks the device.
enum ProtectedFileStore {
    private static let directory: URL = {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ProtectedData", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    static let damagedSuffix = ".damaged"

    static func save<T: Encodable>(_ value: T, key: String) {
        try? write(value, key: key)
    }

    static func write<T: Encodable>(_ value: T, key: String) throws {
        try JSONEncoder().encode(value).write(to: url(key), options: [.atomic, .completeFileProtection])
    }

    static func url(_ key: String) -> URL { directory.appendingPathComponent(key) }

    /// Moves a file that can't be decoded out of the way without losing it.
    static func setAside(key: String) {
        remove(key: key + damagedSuffix)
        try? FileManager.default.moveItem(at: url(key), to: url(key + damagedSuffix))
    }

    static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        let url = directory.appendingPathComponent(key)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Tells a missing file from one that can't be read, such as while the device is locked.
    static func read<T: Decodable>(_ type: T.Type, key: String) throws -> T? {
        do {
            return try JSONDecoder().decode(T.self, from: Data(contentsOf: directory.appendingPathComponent(key)))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    static func remove(key: String) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(key))
    }
}
