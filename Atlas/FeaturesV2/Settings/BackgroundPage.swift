import SwiftUI

/// The background of the whole app. A tap changes every page at once.
struct BackgroundPage: View {
    let preferences: PreferenceStore

    var body: some View {
        AtlasPage {
            Text("Every page, your widgets and the pictures you share use it. The dots keep their colors.")
            BackgroundTiles(preferences: preferences)
        }
        .navigationTitle("Background").navigationBarTitleDisplayMode(.inline)
    }
}

/// Every background as a small page with the person's own dots.
struct BackgroundTiles: View {
    let preferences: PreferenceStore
    var onPick: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var type

    private var chosen: Backdrop { preferences.background ?? .usual(for: preferences.colors) }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
            // Atlas wears neutral rooms while the phone shows no colors, so the tiles of a group look the same then.
            if Look.shared.isGray { Text("Your iPhone shows no colors right now, so all light backgrounds look the same, and so do all dark ones.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
            group("Light", Backdrop.choices(for: preferences.colors, chosen: preferences.background).filter { !$0.isDark })
            group("Dark", Backdrop.choices(for: preferences.colors, chosen: preferences.background).filter(\.isDark))
        }
    }

    private func group(_ title: String, _ choices: [Backdrop]) -> some View {
        AtlasSection(title) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: type.isAccessibilitySize ? 2 : 3), spacing: 10) {
                ForEach(choices, id: \.self) { backdrop in
                    Button { pick(backdrop) } label: { BackgroundTile(backdrop: backdrop, colors: preferences.colors, isChosen: backdrop == chosen) }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("\(backdrop.name), \(backdrop.isDark ? String(localized: "dark") : String(localized: "light"))")
                        .accessibilityAddTraits(backdrop == chosen ? .isSelected : [])
                        .accessibilityIdentifier("background.\(backdrop.rawValue)")
                }
            }
        }
    }

    private func pick(_ backdrop: Backdrop) {
        if backdrop != chosen { HapticPlayer.shared.play(.tick) }
        preferences.change { $0.background = backdrop }
        onPick()
    }
}

private struct BackgroundTile: View {
    let backdrop: Backdrop
    let colors: ColorSet
    let isChosen: Bool

    private static let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        let ink = backdrop.isDark ? Color.white : Tone.ink.color, room = Look.shared.isGray ? backdrop.tones.withoutColor : backdrop.tones
        VStack(spacing: 8) {
            DotPicture.Still(picture: .tile(DotPalette(colors: colors)), use: .now(false), isOnDark: backdrop.isDark).frame(maxWidth: 58)
            Text(backdrop.name).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 6).padding(.vertical, 14).frame(maxWidth: .infinity)
        .background { Image(uiImage: RoomPicture.of(room)).resizable() }
        .clipShape(Self.shape)
        // The page behind can have the same color as the tile, so each tile has an edge of its own.
        .overlay { Self.shape.strokeBorder(isChosen ? AtlasDesign.Ink.primary : AtlasDesign.Ink.primary.opacity(0.22), lineWidth: isChosen ? 2.5 : 0.75) }
        .overlay(alignment: .topTrailing) {
            if isChosen { Image(systemName: "checkmark.circle.fill").font(.body).foregroundStyle(backdrop.isDark ? Tone.ink.color : .white, ink).padding(8) }
        }
        .contentShape(Self.shape)
    }
}

private extension DotPicture {
    /// A small day with lit, half filled and open parts, so a tile shows every kind of dot.
    static func tile(_ palette: DotPalette) -> DotPicture {
        .pentagon(size: 6, core: 2, parts: [.init(.sleep, 1), .init(.energy, 0.6), .init(.protein, 0), .init(.training, 1), .init(.goalStep, 0.5)], body: [.init(.hrv, 1), .init(.pulse, 1)], palette: palette)
    }
}
