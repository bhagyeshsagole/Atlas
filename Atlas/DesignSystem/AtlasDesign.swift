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
        /// Words on the background, and the fill of a main button.
        static let primary = Tone.ink.color
        /// Smaller words. Dark enough for the darkest corner of the background.
        static let secondaryTone = Tone(0x273640)
        static let secondary = secondaryTone.color
        /// Words on a dark button.
        static let onPrimary = Color.white
        static let recessed = Color.white.opacity(0.42)
        static let rule = Tone.ink.color.opacity(0.14)
        /// Something that opens a page or does something.
        static var link: Color { DotRole.goalStep.ink }
        static var training: Color { DotRole.training.ink }
        static var meals: Color { DotRole.energy.ink }
        static var sleep: Color { DotRole.sleep.ink }
        static let warning = Tone(0x8E1B2F).color
        static let success = Tone(0x0B4F46).color

        static func supporting(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? primary : secondary }
        static func prompt(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? primary : secondary.opacity(0.85) }
        static func boundary(_ contrast: ColorSchemeContrast) -> Color { contrast == .increased ? primary : rule }
    }

    static func expansion(reducedMotion: Bool) -> Animation? {
        reducedMotion ? nil : .smooth(duration: 0.28)
    }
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
