import SwiftUI
import UIKit
import WidgetKit

/// Colors and forms of everything Atlas draws outside the app: widgets, the Lock Screen, Live Activities and the Dynamic Island.
struct GlanceStyle: Equatable {
    var palette = DotPalette(colors: .oceanCoral)
    /// The system replaces every color with one: a tinted or clear Home Screen, or the Lock Screen.
    var isFlat = false
    /// Nothing of ours is behind it: StandBy, the Dynamic Island, a dimmed screen.
    var isOnBlack = false
    /// Grayscale or Differentiate Without Color.
    var needsForm = false

    var use: DisplayUse { isFlat ? .gray : needsForm ? .formAndColor : .color }
    var ink: Color { isOnBlack ? .white : Tone.ink.color }
    var soft: Color { isOnBlack ? .white.opacity(0.72) : Tone(0x273640).color }
    var rule: Color { ink.opacity(isOnBlack ? 0.24 : 0.16) }

    /// For words, icons and thin lines with a meaning.
    func words(_ role: DotRole) -> Color {
        if isFlat { return ink }
        return isOnBlack ? palette.tone(role, 0.8).color : palette.text(role).color
    }

    /// For an area with words on it. One color takes over in a flat widget, so the area has to let the words through.
    func area(_ role: DotRole) -> LinearGradient {
        let colors = isFlat ? [Color.white.opacity(0.5), .white.opacity(0.36)]
            : isOnBlack ? [palette.tone(role, 0.42).color, palette.tone(role, 0.28).color] : [palette.tone(role, 0.78).color, palette.tone(role, 0.5).color]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// An area where nothing happened yet.
    var empty: Color { ink.opacity(isOnBlack ? 0.12 : 0.09) }
}

extension EnvironmentValues {
    @Entry var glance = GlanceStyle()
}

/// Reads how the system shows this widget and hands the right style to what is inside.
struct GlanceSurface<Content: View>: View {
    /// The name of the person's `ColorSet`.
    var colors: String?
    /// The Dynamic Island is black whatever the settings say.
    var isOnBlack = false
    @ViewBuilder let content: Content
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var hasRoom
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var style: GlanceStyle {
        let isFlat = mode != .fullColor
        return GlanceStyle(palette: DotPalette(colors: colors.flatMap(ColorSet.init) ?? .oceanCoral), isFlat: isFlat, isOnBlack: isFlat || isOnBlack || !hasRoom,
                           needsForm: differentiate || UIAccessibility.isGrayscaleEnabled)
    }

    var body: some View {
        content
            .foregroundStyle(style.ink)
            .environment(\.glance, style)
            // A widget can't scroll, so the largest text sizes would cut off what matters.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The background of the app, behind a widget.
struct GlanceRoom: View {
    var colors: String?
    var body: some View {
        Image(uiImage: RoomPicture.of(colors.flatMap(ColorSet.init) ?? .oceanCoral, isGray: UIAccessibility.isGrayscaleEnabled))
            .resizable()
            .accessibilityHidden(true)
    }
}

enum GlanceSize { case small, medium, large, tall }

/// A dot picture that never moves, in the style of its surface.
struct GlanceDots: View {
    let picture: DotPicture
    @Environment(\.glance) private var style
    var body: some View { DotPicture.Still(picture: picture, use: style.use, isOnBlack: style.isOnBlack).widgetAccentable() }
}

/// The black ring. It turns light where the system's background is dark.
struct GlanceRing: View {
    var size: CGFloat = 14
    @Environment(\.glance) private var style
    var body: some View {
        Circle()
            .stroke(style.ink, lineWidth: size * 0.18)
            .frame(width: size * 0.84, height: size * 0.84)
            .frame(width: size, height: size)
            .accessibilityLabel("Atlas")
    }
}
