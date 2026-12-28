import SwiftUI

/// The one background of every page: a base with three large, soft lights. The owner approved this gradient on December 26, 2026.
/// It is drawn once into a small picture and stretched, so a page that scrolls never draws it again.
struct AtlasRoom: View {
    /// Pages with a lot to read or type use the lightest part.
    var isCalm = false

    var body: some View {
        Image(uiImage: RoomPicture.of(Look.shared.colors, isGray: Look.shared.isGray))
            .resizable()
            .overlay { if isCalm { Color.white.opacity(0.28) } }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    /// The room behind a page.
    func atlasRoom(calm: Bool = false) -> some View { scrollEdgeEffectStyle(.soft, for: .all).background { AtlasRoom(isCalm: calm) } }
}
