import SwiftUI
import UIKit
import WidgetKit

/// Colors and forms of everything Atlas draws outside the app: widgets, the Lock Screen, Live Activities and the Dynamic Island.
struct GlanceStyle: Equatable {
    var palette = DotPalette(colors: .oceanCoral)
    /// The background the person picked, or the usual one.
    var room = Backdrop.mist.tones
    /// The system replaces every color with one: a tinted or clear Home Screen, or the Lock Screen.
    var isFlat = false
    /// Nothing of ours is behind it: StandBy, the Dynamic Island, a dimmed screen.
    var isOnBlack = false
    /// Grayscale or Differentiate Without Color.
    var needsForm = false
    /// Words on the system's own glass, without a color of ours. The system turns them light or dark for what is behind.
    var isPlain = false

    var use: DisplayUse { isFlat ? .gray : needsForm ? .formAndColor : .color }
    /// Words are white: on black, and on a dark background of ours.
    var isLight: Bool { isOnBlack || room.isDark }
    var ink: Color { isPlain ? .primary : isLight ? .white : Tone.ink.color }
    var soft: Color { isPlain ? .primary.opacity(0.78) : isOnBlack ? .white.opacity(0.72) : isLight ? .white.opacity(0.92) : Tone(0x273640).color }
    var rule: Color { ink.opacity(isLight ? 0.24 : 0.16) }
    /// Signs and numbers on a colored area. The area is light on every background of ours, so they stay dark there.
    var onArea: Color { !isPlain && !isOnBlack && room.isDark ? Tone.ink.color : ink }
    /// A button on the background.
    var button: Color { .white.opacity(isLight ? 0.2 : 0.5) }

    /// For words, icons and thin lines with a meaning.
    func words(_ role: DotRole) -> Color {
        if isFlat || isPlain { return ink }
        return isOnBlack ? palette.tone(role, 0.8).color : palette.text(role, on: room).color
    }

    /// For an area with words on it. One color takes over in a flat widget, so the area has to let the words through.
    func area(_ role: DotRole) -> LinearGradient {
        let colors = isFlat ? [Color.white.opacity(0.5), .white.opacity(0.36)]
            : isOnBlack ? [palette.tone(role, 0.42).color, palette.tone(role, 0.28).color] : [palette.tone(role, 0.78).color, palette.tone(role, 0.5).color]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    /// An area where nothing happened yet.
    var empty: Color { ink.opacity(isLight ? 0.12 : 0.09) }
}

extension EnvironmentValues {
    @Entry var glance = GlanceStyle()
}

/// Reads how the system shows this widget and hands the right style to what is inside.
struct GlanceSurface<Content: View>: View {
    /// The name of the person's `ColorSet`.
    var colors: String?
    /// The name of the `Backdrop` they picked. Nil while they haven't.
    var background: String?
    /// The Dynamic Island is black whatever the settings say.
    var isOnBlack = false
    @ViewBuilder let content: Content
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.showsWidgetContainerBackground) private var hasRoom
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var style: GlanceStyle {
        let isFlat = mode != .fullColor
        return GlanceStyle(palette: DotPalette(colors: colors.flatMap(ColorSet.init) ?? .oceanCoral), room: GlanceRoom.tones(colors, background), isFlat: isFlat, isOnBlack: isFlat || isOnBlack || !hasRoom,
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
    var background: String?

    /// An unknown name counts as not picked, so a widget of an older version still shows something.
    static func tones(_ colors: String?, _ background: String?) -> RoomTones {
        (background.flatMap(Backdrop.init) ?? .usual(for: colors.flatMap(ColorSet.init) ?? .oceanCoral)).tones
    }

    var body: some View {
        let room = Self.tones(colors, background)
        Image(uiImage: RoomPicture.of(UIAccessibility.isGrayscaleEnabled ? room.withoutColor : room))
            .resizable()
            .accessibilityHidden(true)
    }
}

enum GlanceSize { case small, medium, large, tall }

/// A dot picture that never moves, in the style of its surface.
struct GlanceDots: View {
    let picture: DotPicture
    @Environment(\.glance) private var style
    var body: some View { DotPicture.Still(picture: picture, use: style.use, isOnBlack: style.isOnBlack, isOnDark: !style.isOnBlack && style.room.isDark).widgetAccentable() }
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
