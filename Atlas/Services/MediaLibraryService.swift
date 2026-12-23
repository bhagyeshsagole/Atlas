import Foundation

// MARK: - MediaLibraryService
// Stores the media sections (up to 6) of the signed-in account in UserDefaults.
// First section is always the primary category; user can add up to 5 more.

@MainActor
@Observable
final class MediaLibraryService {

    static let shared = MediaLibraryService()

    /// Earlier versions kept one library for everyone who used the device.
    private nonisolated static let sharedKey = "atlas.mediaLibrary.v1"
    private nonisolated static func key(_ account: UUID) -> String { sharedKey + "." + account.atlasId }

    private let defaults: UserDefaults
    private var account: UUID?

    var sections: [MediaSection] = [MediaSection(name: "Workouts")]

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

#if DEBUG
    init(previewSections: [MediaSection]) {
        defaults = .standard
        sections = previewSections
    }
#endif

    // MARK: - Persistence

    /// Loads the library of the account. The earlier shared one goes only to an account that was already signed in
    /// on this device, because it can hold what another person saved.
    func open(_ account: UUID, returning: Bool) {
        self.account = account
        let own = defaults.data(forKey: Self.key(account)), shared = defaults.data(forKey: Self.sharedKey)
        let data = own ?? (returning ? shared : nil)
        let saved = data.flatMap { try? JSONDecoder().decode([MediaSection].self, from: $0) } ?? []
        sections = saved.isEmpty ? [MediaSection(name: "Workouts")] : saved
        if own == nil {
            store()
            if returning { defaults.removeObject(forKey: Self.sharedKey) }
        }
    }

    func forget() {
        account = nil
        sections = [MediaSection(name: "Workouts")]
    }

    nonisolated static func remove(for account: UUID, defaults: UserDefaults = .standard) { defaults.removeObject(forKey: key(account)) }

    private func store() {
        guard let account, let data = try? JSONEncoder().encode(sections) else { return }
        defaults.set(data, forKey: Self.key(account))
    }

    private func persist() {
        store()
        if account != nil { syncWidgetMedia() }
    }

    private func syncWidgetMedia() {
        // Moves the older values to today first, because the new date below covers the whole file.
        guard var snapshot = WidgetSnapshotStore.load()?.on(.now) else { return }
        snapshot.mediaItems = sections
            .flatMap(\.items)
            .prefix(24)
            .map {
                WidgetMediaInfo(
                    id: $0.id,
                    title: $0.title,
                    urlString: $0.urlString,
                    platform: $0.platform.rawValue
                )
            }
        snapshot.generatedAt = Date()
        try? WidgetSnapshotStore.save(snapshot)
        WidgetSnapshotStore.reloadWidgets()
    }

    // MARK: - Section Management

    var canAddSection: Bool { sections.count < 6 }

    func addSection(name: String) {
        guard canAddSection else { return }
        sections.append(MediaSection(name: name))
        persist()
    }

    func renameSection(id: UUID, name: String) {
        guard let idx = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[idx].name = name
        persist()
    }

    func deleteSection(id: UUID) {
        sections.removeAll { $0.id == id }
        persist()
    }

    // MARK: - Item Management

    func addItem(
        to sectionId: UUID,
        urlString: String,
        customTitle: String?
    ) async throws {
        guard sections.contains(where: { $0.id == sectionId }) else { return }

        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let platform = MediaPlatform.detect(from: trimmed)

        var title: String
        var thumbnailURL: String? = nil

        if platform == .youtube, let videoId = extractYouTubeVideoId(from: trimmed) {
            let fetched = await fetchYouTubeTitle(videoId: videoId)
            title = customTitle?.trimmingCharacters(in: .whitespaces).isEmpty == false
                ? customTitle!
                : (fetched ?? videoId)
            thumbnailURL = "https://img.youtube.com/vi/\(videoId)/hqdefault.jpg"
        } else {
            title = customTitle?.trimmingCharacters(in: .whitespaces).isEmpty == false
                ? customTitle!
                : platform.displayName
        }

        let item = MediaItem(
            title: title,
            urlString: trimmed,
            platform: platform,
            thumbnailURL: thumbnailURL
        )
        // The section can be gone by the time the title has loaded.
        guard let idx = sections.firstIndex(where: { $0.id == sectionId }) else { return }
        sections[idx].items.insert(item, at: 0)
        persist()
    }

    func deleteItem(id: UUID, from sectionId: UUID) {
        guard let sIdx = sections.firstIndex(where: { $0.id == sectionId }) else { return }
        sections[sIdx].items.removeAll { $0.id == id }
        persist()
    }

    // MARK: - YouTube helpers

    func extractYouTubeVideoId(from urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns: [String] = [
            #"(?:youtube\.com\/watch\?.*v=)([a-zA-Z0-9_-]{11})"#,
            #"(?:youtu\.be\/)([a-zA-Z0-9_-]{11})"#,
            #"(?:youtube\.com\/embed\/)([a-zA-Z0-9_-]{11})"#,
            #"(?:youtube\.com\/shorts\/)([a-zA-Z0-9_-]{11})"#,
            #"(?:youtube\.com\/live\/)([a-zA-Z0-9_-]{11})"#,
            #"^([a-zA-Z0-9_-]{11})$"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(
                   in: trimmed,
                   range: NSRange(trimmed.startIndex..., in: trimmed)
               ),
               let range = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[range])
            }
        }
        return nil
    }

    private func fetchYouTubeTitle(videoId: String) async -> String? {
        let oembedURL = "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoId)&format=json"
        guard let url = URL(string: oembedURL) else { return nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return json?["title"] as? String
        } catch {
            return nil
        }
    }
}
