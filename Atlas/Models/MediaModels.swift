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

    var accentColor: Color {
        switch self {
        case .youtube:      return Color(hex: "FF4444")
        case .spotify:      return Color(hex: "1DB954")
        case .soundcloud:   return Color(hex: "FF5500")
        case .appleMusic:   return Color(hex: "FC3C44")
        case .applePodcast: return Color(hex: "B455F5")
        }
    }

    var cardGradient: [Color] {
        switch self {
        case .youtube:      return [Color(hex: "2C1010"), Color(hex: "141010")]
        case .spotify:      return [Color(hex: "0D2A14"), Color(hex: "081510")]
        case .soundcloud:   return [Color(hex: "2C1800"), Color(hex: "141008")]
        case .appleMusic:   return [Color(hex: "2C0A12"), Color(hex: "14060A")]
        case .applePodcast: return [Color(hex: "1E0A2C"), Color(hex: "100518")]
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
