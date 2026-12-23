import SwiftUI

// MARK: - MediaLibraryView
// Vertically-stacked media sections. Each section supports YouTube, Spotify,
// SoundCloud, Apple Music, and Apple Podcasts. Up to 6 sections total.
// Users can rename and delete sections; long-press a card to remove it.

struct MediaLibraryView: View {

    let userId: UUID
    @Bindable var service: MediaLibraryService
    var onAddWorkoutGroup: (() -> Void)? = nil

    @State private var showAddSection = false
    @State private var newSectionName = ""
    @State private var renamingSection: MediaSection? = nil
    @State private var renameText = ""
    @State private var addingItemToSection: MediaSection? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.lg) {
            ForEach(service.sections) { section in
                mediaSectionView(section)
            }

            if service.canAddSection {
                addSectionButton
            }
        }
        // Add new section
        .alert("New Section", isPresented: $showAddSection) {
            TextField("Section name", text: $newSectionName)
                .autocorrectionDisabled()
            Button("Add") {
                let name = newSectionName.trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty else { return }
                service.addSection(name: name)
                newSectionName = ""
            }
            Button("Cancel", role: .cancel) { newSectionName = "" }
        } message: {
            Text("Name this media section.")
        }
        // Rename section
        .alert("Rename Section", isPresented: Binding(
            get: { renamingSection != nil },
            set: { if !$0 { renamingSection = nil } }
        )) {
            TextField("Name", text: $renameText)
                .autocorrectionDisabled()
            Button("Rename") {
                if let s = renamingSection {
                    let name = renameText.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { service.renameSection(id: s.id, name: name) }
                }
                renamingSection = nil
            }
            Button("Cancel", role: .cancel) { renamingSection = nil }
        } message: {
            Text("Enter a new name for this section.")
        }
        // Add media item
        .sheet(item: $addingItemToSection) { section in
            AddMediaItemSheet(section: section, service: service)
                .presentationBackground(Theme.background)
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: - Section View

    private func mediaSectionView(_ section: MediaSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack {
                Text(section.name)
                    .font(Theme.Font.title2)
                    .foregroundStyle(Theme.textPrimary)

                Spacer()

                // Rename / delete menu
                Menu {
                    Button {
                        renameText = section.name
                        renamingSection = section
                    } label: {
                        Label("Rename", systemImage: "pencil")
                    }

                    if service.sections.count > 1 {
                        Button(role: .destructive) {
                            service.deleteSection(id: section.id)
                        } label: {
                            Label("Delete Section", systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)

                // Add item button
                Button {
                    addingItemToSection = section
                } label: {
                    ZStack {
                        Circle().fill(Theme.accent).frame(width: 32, height: 32)
                        Image(systemName: "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .buttonStyle(.plain)
            }

            // Content
            if section.items.isEmpty {
                emptyCard(for: section)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(section.items) { item in
                            MediaItemCard(item: item) {
                                service.deleteItem(id: item.id, from: section.id)
                            }
                        }
                    }
                    .padding(.horizontal, 1)
                }
            }
        }
    }

    private func emptyCard(for section: MediaSection) -> some View {
        Button { addingItemToSection = section } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color(hex: "1C1C1E"))
                    .frame(width: 280, height: 160)
                VStack(spacing: 10) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(Theme.textSecondary)
                    Text("Add to \(section.name)")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Add Section Button

    private var addSectionButton: some View {
        Menu {
            Button {
                newSectionName = ""
                showAddSection = true
            } label: { Label("Media Section", systemImage: "play.rectangle") }
            if let onAddWorkoutGroup {
                Button(action: onAddWorkoutGroup) {
                    Label("Workout Group", systemImage: "folder.fill")
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.sm) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(Theme.accent)
                Text("Add Section")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.accent)
                Spacer()
            }
            .padding(.vertical, Theme.Spacing.sm)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - MediaItemCard

private struct MediaItemCard: View {
    let item: MediaItem
    let onDelete: () -> Void

    var body: some View {
        Button {
            if let url = item.openURL {
                UIApplication.shared.open(url)
            }
        } label: {
            cardContent
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private var cardContent: some View {
        if item.platform == .youtube, let thumbURL = item.thumbnailURL {
            youtubeCard(thumbURL: thumbURL)
        } else {
            platformCard
        }
    }

    private func youtubeCard(thumbURL: String) -> some View {
        ZStack(alignment: .bottom) {
            CachedThumbnailImage(urlString: thumbURL) { platformCardBackground }
                .frame(width: 280, height: 160)
                .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.75)],
                startPoint: .center,
                endPoint: .bottom
            )

            HStack(spacing: 6) {
                Image(systemName: item.platform.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(item.platform.accentColor)
                Text(item.title)
                    .font(Theme.Font.callout)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 280, height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var platformCard: some View {
        ZStack {
            platformCardBackground

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: item.platform.icon)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(item.platform.accentColor)
                    Text(item.platform.displayName)
                        .font(Theme.Font.micro)
                        .fontWeight(.bold)
                        .foregroundStyle(item.platform.accentColor.opacity(0.8))
                }
                Spacer()
                Text(item.title)
                    .font(Theme.Font.callout)
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(width: 280, height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var platformCardBackground: some View {
        LinearGradient(
            colors: item.platform.cardGradient,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(
            item.platform.accentColor.opacity(0.04)
        )
    }
}

// MARK: - AddMediaItemSheet

private struct AddMediaItemSheet: View {
    let section: MediaSection
    @Bindable var service: MediaLibraryService

    @Environment(\.dismiss) private var dismiss
    @State private var urlText   = ""
    @State private var titleText = ""
    @State private var isAdding  = false
    @State private var errorMessage: String? = nil

    private var detectedPlatform: MediaPlatform? {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return MediaPlatform.detect(from: trimmed)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: Theme.Spacing.lg) {
                Spacer().frame(height: Theme.Spacing.sm)

                // Platform preview
                if let platform = detectedPlatform {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: platform.icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(platform.accentColor)
                        Text(platform.displayName)
                            .font(Theme.Font.callout)
                            .foregroundStyle(platform.accentColor)
                        Spacer()
                    }
                    .padding(Theme.Spacing.sm)
                    .background(
                        RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                            .fill(platform.accentColor.opacity(0.1))
                    )
                }

                // URL field
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text("PASTE LINK")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)

                    TextField("YouTube, Spotify, SoundCloud, Apple Music…", text: $urlText)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(Theme.Spacing.md)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                .fill(Color(hex: "1C1C1E"))
                        )
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                }

                // Optional title (required for non-YouTube)
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    HStack {
                        Text("TITLE")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                        if detectedPlatform == .youtube {
                            Text("· auto-fetched for YouTube")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary.opacity(0.5))
                        }
                    }
                    TextField("Optional, leave blank to auto-detect", text: $titleText)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(Theme.Spacing.md)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                .fill(Color(hex: "1C1C1E"))
                        )
                        .autocorrectionDisabled()
                }

                if let err = errorMessage {
                    Text(err)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Add button
                Button {
                    guard !urlText.isEmpty else { return }
                    isAdding = true
                    errorMessage = nil
                    Task {
                        defer { isAdding = false }
                        do {
                            try await service.addItem(
                                to: section.id,
                                urlString: urlText,
                                customTitle: titleText.isEmpty ? nil : titleText
                            )
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        if isAdding {
                            ProgressView().tint(.white).scaleEffect(0.85)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text(isAdding ? "Adding…" : "Add to \(section.name)")
                            .font(Theme.Font.rounded(15, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(
                        Capsule().fill(urlText.isEmpty ? Theme.accent.opacity(0.4) : Theme.accent)
                    )
                }
                .buttonStyle(.plain)
                .disabled(urlText.isEmpty || isAdding)

                Spacer()
            }
            .padding(.horizontal, Theme.Spacing.md)
            .atlasBackground()
            .navigationTitle("Add to \(section.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }.tint(Theme.accent)
                }
            }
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
                Color(hex: "1C1C1E").shimmer()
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

// MARK: - Shimmer

private struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0),
                            Color.white.opacity(0.08),
                            Color.white.opacity(0),
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 2)
                    .offset(x: phase * geo.size.width * 2)
                }
                .clipped()
                .allowsHitTesting(false)
            )
            .onAppear {
                withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) {
                    phase = 1
                }
            }
    }
}

private extension View {
    func shimmer() -> some View {
        modifier(ShimmerModifier())
    }
}
