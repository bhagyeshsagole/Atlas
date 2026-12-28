import SwiftUI
import UIKit

/// Spacing, type and ink of every page. Colors with a meaning come from `DotRole`.
enum AtlasDesign {
    enum Space {
        static let hair: CGFloat = 4
        static let tight: CGFloat = 8
        static let related: CGFloat = 12
        static let inset: CGFloat = 16
        static let gutter: CGFloat = 20
        static let group: CGFloat = 24
        static let section: CGFloat = 32
        static let breakBetweenSections: CGFloat = 48
    }

    enum Layout {
        static let hit: CGFloat = 44
        static let control: CGFloat = 54
        static let fieldRadius: CGFloat = 12
        static let groupRadius: CGFloat = 24
        static let formWidth: CGFloat = 520
        static let readingWidth: CGFloat = 680

        static func gutter(for size: UserInterfaceSizeClass?) -> CGFloat {
            size == .regular ? Space.section : Space.gutter
        }
    }

    enum TypeStyle {
        /// Only for the word Atlas.
        static let wordmark = Font.system(.largeTitle, design: .serif, weight: .bold)
        static let masthead = Font.title.weight(.semibold)
        static let heading = Font.title3.weight(.semibold)
        static let metric = Font.title.weight(.light).monospacedDigit()
        static let action = Font.headline
        static let prose = Font.body
        static let support = Font.subheadline
        static let unit = Font.caption
    }

    enum Ink {
        /// Words on the background, and the fill of a main button. Dark on a light background and white on a dark one.
        static var primary: Color { Look.shared.tokens.ink }
        /// Smaller words. They reach 4.5 to 1 in every corner of every background.
        static var secondary: Color { Look.shared.tokens.soft }
        /// Words on a main button.
        static var onPrimary: Color { Look.shared.tokens.onInk }
        /// Signs on the color of a part, such as a badge. Those colors are light on every background.
        static let onColor = Tone.ink.color
        static var recessed: Color { Look.shared.tokens.recessed }
        static var rule: Color { Look.shared.tokens.rule }
        /// Something that opens a page or does something.
        static var link: Color { DotRole.goalStep.ink }
        static var training: Color { DotRole.training.ink }
        static var meals: Color { DotRole.energy.ink }
        static var sleep: Color { DotRole.sleep.ink }
        static var warning: Color { Look.shared.tokens.warning }
        static var success: Color { Look.shared.tokens.success }
        static var caution: Color { Look.shared.tokens.caution }
        /// A switch that is on.
        static var track: Color { Look.shared.tokens.track }

        static func supporting(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? primary : secondary }
        static func prompt(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? primary : Look.shared.tokens.isDark ? secondary : secondary.opacity(0.85) }
        static func boundary(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? primary : rule }
    }

    /// The white that lies on the background and makes a box, a row or a chip. A dark background needs far less of it for the same step.
    enum Paper {
        private static var isDark: Bool { Look.shared.tokens.isDark }

        /// For chips, tiles and whatever is chosen in a row. The strength counts on a light background.
        static func white(_ strength: Double) -> Color { .white.opacity(isDark ? strength * 0.2 : strength) }
        /// A row of a form, or a group on the older pages.
        static func sheet(_ strength: Double, dark: Double = 0.11) -> Color { .white.opacity(isDark ? dark : strength) }
        static func box(_ top: Double, _ bottom: Double) -> LinearGradient { slope(isDark ? RoomTones.box : top, isDark ? 0.08 : bottom) }
        static var edge: LinearGradient { slope(isDark ? 0.35 : 0.95, isDark ? 0.1 : 0.35) }
        /// Instead of all of these with Reduce Transparency.
        static var solid: Color { Look.shared.tokens.solid }
        /// Over the background of pages with a lot to read or type: lighter when it is light, darker when it is dark.
        static var calm: Color { isDark ? .black.opacity(0.2) : .white.opacity(0.28) }

        /// Over a page that waits for an answer.
        static var scrim: Color { isDark ? .black.opacity(0.45) : .white.opacity(0.35) }

        private static func slope(_ top: Double, _ bottom: Double) -> LinearGradient { LinearGradient(colors: [.white.opacity(top), .white.opacity(bottom)], startPoint: .topLeading, endPoint: .bottomTrailing) }
    }

    static func expansion(reducedMotion: Bool) -> Animation? {
        reducedMotion ? nil : .smooth(duration: 0.28)
    }
}

/// The system's switch. Its white knob needs a track that isn't white.
struct AtlasSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Toggle(configuration).toggleStyle(.switch).tint(AtlasDesign.Ink.track) }
}

struct AtlasActionStyle: ButtonStyle {
    enum Emphasis { case primary, secondary }

    let emphasis: Emphasis
    var showsProgress = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        let primary = emphasis == .primary
        configuration.label
            .font(AtlasDesign.TypeStyle.action)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, AtlasDesign.Space.inset)
            .padding(.vertical, AtlasDesign.Space.related)
            .frame(maxWidth: .infinity, minHeight: AtlasDesign.Layout.control)
            .foregroundStyle(primary ? AtlasDesign.Ink.onPrimary : AtlasDesign.Ink.primary)
            .background(primary ? AtlasDesign.Ink.primary : AtlasDesign.Ink.recessed, in: Capsule())
            .overlay {
                if !primary && contrast == .increased {
                    Capsule().strokeBorder(AtlasDesign.Ink.primary, lineWidth: 2)
                }
            }
            .contentShape(Capsule())
            .opacity(!isEnabled && !showsProgress ? 0.55 : configuration.isPressed ? 0.78 : 1)
    }
}
