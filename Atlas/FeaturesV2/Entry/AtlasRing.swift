import SwiftUI

/// The Atlas logo in the proportions of the app icon. It is black in Light and white in Dark.
struct AtlasRing: View {
    /// The size of the system launch image, so the mark keeps its size as the app opens.
    static let diameter: CGFloat = 160
    var diameter = Self.diameter

    var body: some View {
        Circle()
            .strokeBorder(AtlasDesign.Ink.primary, lineWidth: diameter * 5 / 38)
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}
