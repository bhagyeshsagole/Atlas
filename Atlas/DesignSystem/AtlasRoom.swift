import SwiftUI

/// The one background of every page: a base with three large, soft lights. The owner approved this gradient on December 26, 2026, and a choice of colors for it on December 27.
/// It is drawn once into a small picture and stretched, so a page that scrolls never draws it again.
struct AtlasRoom: View {
    /// Pages with a lot to read or type are lighter on a light background and darker on a dark one.
    var isCalm = false

    var body: some View {
        Image(uiImage: RoomPicture.of(Look.shared.room))
            .resizable()
            .overlay { if isCalm { AtlasDesign.Paper.calm } }
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

extension View {
    /// For a picture to share. Its words, its background and the system's own lines come from the same look.
    func asPicture() -> some View { environment(\.colorScheme, Look.shared.tokens.isDark ? .dark : .light) }

    /// The room behind a page.
    func atlasRoom(calm: Bool = false) -> some View { scrollEdgeEffectStyle(.soft, for: .all).background { AtlasRoom(isCalm: calm) } }
}
