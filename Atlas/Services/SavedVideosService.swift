import OSLog
import Foundation
import Supabase

// MARK: - SavedVideo

struct SavedVideo: Identifiable, Codable {
    let id: UUID
    let user_id: UUID
    let youtube_video_id: String
    let title: String
    let thumbnail_url: String
    let added_at: String

    var watchURL: URL? {
        URL(string: "https://www.youtube.com/watch?v=\(youtube_video_id)")
    }
}

// MARK: - SavedVideosService

@MainActor
@Observable
final class SavedVideosService {

    static let shared = SavedVideosService()

    private let supabase: SupabaseClient

    init(supabase: SupabaseClient = SupabaseService.shared.client) {
        self.supabase = supabase
    }
    private let cacheKey = "savedVideos.cache"

    var videos: [SavedVideo] = []
    var isLoading = false

    // MARK: - Local cache

    private func restoreCache(userId: UUID) {
        guard let cached = ProtectedFileStore.load([SavedVideo].self, key: cacheKey + userId.atlasId),
              !cached.isEmpty else { return }
        videos = cached
    }

    private func persistCache(userId: UUID) {
        ProtectedFileStore.save(videos, key: cacheKey + userId.atlasId)
    }

    /// The cache file stays, because it belongs to one account.
    func forget() { videos = [] }

    // MARK: - Load

    func loadVideos(userId: UUID) async {
        // Show cached videos immediately so the section never flashes empty
        if videos.isEmpty { restoreCache(userId: userId) }

        isLoading = true
        defer { isLoading = false }
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "saved_videos", userId: userIdValue)
        do {
            let rows: [SavedVideo] = try await supabase
                .from("saved_videos")
                .select()
                .eq("user_id", value: userIdValue)
                .order("added_at", ascending: false)
                .execute()
                .value
            guard supabase.isSignedIn(as: userId) else { return }
            videos = rows
            persistCache(userId: userId)
        } catch {
            AppLogger.data.error("[SavedVideosService] loadVideos failed: \(error)")
            // Keep showing cached videos on network failure
        }
    }

    // MARK: - Add Video

    func addVideo(userId: UUID, urlString: String) async throws {
        guard let videoId = extractVideoId(from: urlString) else {
            throw VideoError.invalidURL
        }

        let title = await fetchTitle(videoId: videoId) ?? videoId
        let thumbnailURL = "https://img.youtube.com/vi/\(videoId)/hqdefault.jpg"

        struct InsertRow: Encodable {
            let user_id: String
            let youtube_video_id: String
            let title: String
            let thumbnail_url: String
        }

        let row = InsertRow(
            user_id: userId.atlasId,
            youtube_video_id: videoId,
            title: title,
            thumbnail_url: thumbnailURL
        )

        try await supabase
            .from("saved_videos")
            .insert(row)
            .execute()

        await loadVideos(userId: userId)
    }

    // MARK: - Delete

    func deleteVideo(id: UUID, userId: UUID) async throws {
        let userIdValue = userId.atlasId
        SupabaseService.shared.logUserScopedQuery(table: "saved_videos", userId: userIdValue)
        try await supabase
            .from("saved_videos")
            .delete()
            .eq("id", value: id.uuidString)
            .eq("user_id", value: userIdValue)
            .execute()
        videos.removeAll { $0.id == id }
        persistCache(userId: userId)
    }

    // MARK: - Helpers

    func extractVideoId(from urlString: String) -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)

        // Regex patterns covering all known YouTube URL formats
        let patterns: [String] = [
            #"(?:youtube\.com\/watch\?.*v=)([a-zA-Z0-9_-]{11})"#,  // youtube.com/watch?v=ID
            #"(?:youtu\.be\/)([a-zA-Z0-9_-]{11})"#,                  // youtu.be/ID
            #"(?:youtube\.com\/embed\/)([a-zA-Z0-9_-]{11})"#,         // youtube.com/embed/ID
            #"(?:youtube\.com\/live\/)([a-zA-Z0-9_-]{11})"#,          // youtube.com/live/ID
            #"(?:youtube\.com\/shorts\/)([a-zA-Z0-9_-]{11})"#,        // youtube.com/shorts/ID
            #"(?:youtube\.com\/v\/)([a-zA-Z0-9_-]{11})"#,             // youtube.com/v/ID
            #"^([a-zA-Z0-9_-]{11})$"#                                  // bare video ID
        ]

        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let range = Range(match.range(at: 1), in: trimmed) {
                return String(trimmed[range])
            }
        }

        return nil
    }

    private func fetchTitle(videoId: String) async -> String? {
        let oembedURLString = "https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=\(videoId)&format=json"
        guard let url = URL(string: oembedURLString) else { return nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            return json?["title"] as? String
        } catch {
            return nil
        }
    }

    enum VideoError: LocalizedError {
        case invalidURL
        var errorDescription: String? {
            switch self {
            case .invalidURL: return "Could not extract a video ID from that URL. Please try a youtube.com or youtu.be link."
            }
        }
    }
}
