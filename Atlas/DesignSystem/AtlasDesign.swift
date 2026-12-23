import SwiftUI
import UIKit

/// Native surface roles. Keep data and controls independent of the athlete's display settings.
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
        static let groupRadius: CGFloat = 20
        static let formWidth: CGFloat = 520
        static let readingWidth: CGFloat = 680

        static func gutter(for size: UserInterfaceSizeClass?) -> CGFloat {
            size == .regular ? Space.section : Space.gutter
        }
    }

    enum TypeStyle {
        static let masthead = Font.system(.largeTitle, design: .serif, weight: .bold)
        static let heading = Font.title2.weight(.semibold)
        static let metric = Font.title.monospacedDigit()
        static let action = Font.headline
        static let prose = Font.body
        static let support = Font.callout
        static let unit = Font.caption
    }

    enum Ink {
        static let background = Color(uiColor: .systemBackground)
        static let recessed = Color(uiColor: .secondarySystemBackground)
        static let primary = Color(uiColor: .label)
        static let rule = Color(uiColor: .separator)
        static let link = Color(uiColor: .link)
        static let training = Color(uiColor: .systemTeal)
        static let meals = Color(uiColor: .systemOrange)
        static let sleep = Color(uiColor: .systemIndigo)
        static let warning = Color(uiColor: .systemRed)
        static let success = Color(uiColor: .systemGreen)

        static func supporting(_ contrast: ColorSchemeContrast) -> Color {
            contrast == .increased ? primary : Color(uiColor: .secondaryLabel)
        }

        static func prompt(_ contrast: ColorSchemeContrast) -> Color {
            contrast == .increased ? primary : primary.opacity(0.68)
        }

        static func boundary(_ contrast: ColorSchemeContrast) -> Color {
            contrast == .increased ? primary : rule
        }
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
            .foregroundStyle(primary ? AtlasDesign.Ink.background : AtlasDesign.Ink.primary)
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
