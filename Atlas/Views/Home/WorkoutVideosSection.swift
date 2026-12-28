import SwiftUI

/// Links to videos, music and podcasts in up to six sections.
struct MediaLibraryView: View {
    let userId: UUID
    @Bindable var service: MediaLibraryService
    var onAddWorkoutGroup: (() -> Void)?
    @State private var asksName = false
    @State private var name = ""
    @State private var renaming: MediaSection?
    @State private var adding: MediaSection?

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
            ForEach(service.sections) { section($0) }
            if service.canAddSection {
                Menu("Add a section") {
                    Button("For videos and music", systemImage: "play.rectangle") { (name, asksName) = ("", true) }
                    if let onAddWorkoutGroup { Button("A group of workouts", systemImage: "folder", action: onAddWorkoutGroup) }
                }
                .buttonStyle(ChipStyle())
            }
        }
        .alert("New section", isPresented: $asksName) {
            TextField("Name", text: $name)
            Button("Add") { if !name.trimmed.isEmpty { service.addSection(name: name.trimmed) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename section", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { section in
            TextField("Name", text: $name)
            Button("Rename") { if !name.trimmed.isEmpty { service.renameSection(id: section.id, name: name.trimmed) } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $adding) { AddMediaItemSheet(section: $0, service: service).presentationDetents([.medium, .large]) }
    }

    private func section(_ section: MediaSection) -> some View {
        AtlasSection(section.name) {
            if section.items.isEmpty {
                Text("Keep links to videos, music and podcasts here.").foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .top, spacing: AtlasDesign.Space.related) {
                        ForEach(section.items) { item in MediaItemCard(item: item) { service.deleteItem(id: item.id, from: section.id) } }
                    }
                }
                .scrollClipDisabled()
            }
            Button("Add a link") { adding = section }.buttonStyle(ChipStyle())
        } more: {
            OptionsMenu("Options for \(section.name)") {
                Button("Rename", systemImage: "pencil") { (name, renaming) = (section.name, section) }
                if service.sections.count > 1 { Button("Delete section", systemImage: "trash", role: .destructive) { service.deleteSection(id: section.id) } }
            }
        }
    }
}

private struct MediaItemCard: View {
    let item: MediaItem
    let onDelete: () -> Void
    @Environment(\.openURL) private var openURL
    @ScaledMetric private var width = 220.0

    var body: some View {
        Button { if let url = item.openURL { openURL(url) } } label: {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                Group {
                    if item.platform == .youtube, let address = item.thumbnailURL { CachedThumbnailImage(urlString: address) { plain } } else { plain }
                }
                .frame(width: min(width, 300), height: min(width, 300) * 0.56).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(item.platform.displayName).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            .frame(width: min(width, 300), alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive, action: onDelete) }
        .accessibilityElement(children: .combine).accessibilityAction(named: "Remove", onDelete)
    }

    private var plain: some View {
        AtlasDesign.Ink.recessed.overlay { Image(systemName: item.platform.icon).font(.title).foregroundStyle(AtlasDesign.Ink.secondary) }
    }
}

private struct AddMediaItemSheet: View {
    let section: MediaSection
    @Bindable var service: MediaLibraryService
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var title = ""
    @State private var isAdding = false
    @State private var problem: String?

    private var platform: MediaPlatform? { link.trimmed.isEmpty ? nil : MediaPlatform.detect(from: link.trimmed) }

    var body: some View {
        NavigationStack {
            AtlasForm {
                Section {
                    TextField("Paste a link", text: $link).autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL).textContentType(.URL)
                    TextField(platform == .youtube ? "Title, or leave it empty for the video’s own" : "Title", text: $title)
                } footer: { Text(platform.map { "This opens in \($0.displayName)." } ?? "Works with YouTube, Spotify, SoundCloud, Apple Music and Apple Podcasts.") }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
            }
            .navigationTitle("Add to \(section.name)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { if isAdding { ProgressView() } else { Button("Add", action: add).disabled(link.trimmed.isEmpty) } }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private func add() {
        (isAdding, problem) = (true, nil)
        Task {
            defer { isAdding = false }
            do {
                try await service.addItem(to: section.id, urlString: link, customTitle: title.isEmpty ? nil : title)
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}

// MARK: - Thumbnail Cache
// AsyncImage has no cross-appearance cache of its own, so scrolling the saved-media
// carousel re-fetched and re-decoded the same YouTube thumbnail every time a card
// re-entered the screen. This keeps decoded images in memory keyed by URL.

@MainActor
private final class ThumbnailImageCache {
    static let shared = ThumbnailImageCache()
    private let cache = NSCache<NSString, UIImage>()
    private init() {}

    func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func setImage(_ image: UIImage, for key: String) { cache.setObject(image, forKey: key as NSString) }
}

private struct CachedThumbnailImage<Failure: View>: View {
    let urlString: String
    @ViewBuilder let failureContent: () -> Failure

    @State private var uiImage: UIImage?
    @State private var didFail = false
    @Environment(\.atlasPreviewMode) private var previewMode

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if didFail {
                failureContent()
            } else {
                AtlasDesign.Ink.recessed
            }
        }
        .task(id: urlString) {
            guard !previewMode else { return }
            uiImage = nil
            didFail = false
            await load()
        }
    }

    private func load() async {
        if let cached = ThumbnailImageCache.shared.image(for: urlString) {
            uiImage = cached
            return
        }
        guard let url = URL(string: urlString) else {
            didFail = true
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let decoded = UIImage(data: data) else {
                if !Task.isCancelled { didFail = true }
                return
            }
            ThumbnailImageCache.shared.setImage(decoded, for: urlString)
            if !Task.isCancelled { uiImage = decoded }
        } catch {
            if !Task.isCancelled { didFail = true }
        }
    }
}
