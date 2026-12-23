import Foundation
import Supabase
import Testing
@testable import Atlas

@MainActor
@Suite("F-451, F-512 saved media", .localDatabase)
struct DBSavedVideosTests {
    @Test func access() async throws {
        let circle = try await Circle()
        let row = try await circle.athlete.client.add("saved_videos", ["user_id": circle.athlete.key, "youtube_video_id": "abc123", "title": "Form", "thumbnail_url": "https://example.com/a.jpg"])
        try await Contract(table: "saved_videos", change: ["title": "Squat form"]).check(circle, row: row, match: ["id": try #require(row["id"]?.stringValue)])
    }

    @Test("The app lists and deletes its own videos")
    func app() async throws {
        let athlete = try await LocalDatabase.person()
        try await athlete.client.add("saved_videos", ["user_id": athlete.key, "youtube_video_id": "abc123", "title": "Form", "thumbnail_url": "https://example.com/a.jpg"])
        let service = SavedVideosService(supabase: athlete.client)
        await service.loadVideos(userId: athlete.id)
        let video = try #require(service.videos.first)
        #expect(video.title == "Form")
        try await service.deleteVideo(id: video.id, userId: athlete.id)
        #expect(await athlete.client.visible("saved_videos", [:]).isEmpty)
        ProtectedFileStore.remove(key: "savedVideos.cache" + athlete.id.atlasId)
    }
}
