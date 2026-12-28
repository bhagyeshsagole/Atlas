import SwiftUI

// MARK: - MediaPlatform

enum MediaPlatform: String, Codable, CaseIterable {
    case youtube
    case spotify
    case soundcloud
    case appleMusic
    case applePodcast

    static func detect(from urlString: String) -> MediaPlatform {
        let url = urlString.lowercased()
        if url.contains("youtube.com") || url.contains("youtu.be") { return .youtube }
        if url.contains("spotify.com")                             { return .spotify }
        if url.contains("soundcloud.com")                          { return .soundcloud }
        if url.contains("music.apple.com")                         { return .appleMusic }
        if url.contains("podcasts.apple.com")                      { return .applePodcast }
        return .youtube
    }

    var displayName: String {
        switch self {
        case .youtube:      return "YouTube"
        case .spotify:      return "Spotify"
        case .soundcloud:   return "SoundCloud"
        case .appleMusic:   return "Apple Music"
        case .applePodcast: return "Podcasts"
        }
    }

    var icon: String {
        switch self {
        case .youtube:      return "play.rectangle.fill"
        case .spotify:      return "music.note"
        case .soundcloud:   return "waveform"
        case .appleMusic:   return "music.note.list"
        case .applePodcast: return "mic.fill"
        }
    }
}

// MARK: - MediaItem

struct MediaItem: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var urlString: String
    var platform: MediaPlatform
    var thumbnailURL: String?

    init(
        id: UUID = UUID(),
        title: String,
        urlString: String,
        platform: MediaPlatform,
        thumbnailURL: String? = nil
    ) {
        self.id = id
        self.title = title
        self.urlString = urlString
        self.platform = platform
        self.thumbnailURL = thumbnailURL
    }

    var openURL: URL? { URL(string: urlString) }

    static func == (lhs: MediaItem, rhs: MediaItem) -> Bool { lhs.id == rhs.id }
}

// MARK: - MediaSection

struct MediaSection: Codable, Identifiable, Equatable {
    var id: UUID
    var name: String
    var items: [MediaItem]

    init(id: UUID = UUID(), name: String, items: [MediaItem] = []) {
        self.id = id
        self.name = name
        self.items = items
    }

    static func == (lhs: MediaSection, rhs: MediaSection) -> Bool { lhs.id == rhs.id }
}
