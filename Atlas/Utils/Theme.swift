import SwiftUI
import UIKit

// MARK: - Atlas Design System

enum Theme {
    /// The room is a picture, `AtlasRoom`. This is its base tone, for the few places that need one flat color.
    static var background: Color { Look.shared.tokens.base }
    static var cardBackground: Color { AtlasDesign.Paper.sheet(0.34) }
    static var cardBackgroundElevated: Color { AtlasDesign.Paper.sheet(0.5, dark: 0.16) }
    static let surfaceGlass = Color.clear
    static var textPrimary: Color { AtlasDesign.Ink.primary }
    static var textSecondary: Color { AtlasDesign.Ink.secondary }
    static var textTertiary: Color { AtlasDesign.Ink.secondary }
    /// Words on a main button or on one of the word colors below.
    static var onAccent: Color { AtlasDesign.Ink.onPrimary }

    // Every sport and value takes its color from the person's set. Cool is what they did, warm how the body answered.
    static var accent: Color { DotRole.goalStep.ink }
    static var accentSecondary: Color { AtlasDesign.Ink.primary }
    static var accentRunning: Color { DotRole.goalStep.ink }
    static var accentLifting: Color { DotRole.training.ink }
    static var accentStretching: Color { DotRole.sleep.ink }
    static var accentClimbing: Color { DotRole.protein.ink }
    static var accentSwimming: Color { DotRole.energy.ink }
    static var accentCycling: Color { DotRole.goalStep.ink }
    static var accentYoga: Color { DotRole.sleep.ink }
    static var accentHiking: Color { DotRole.training.ink }
    static var highlight: Color { DotRole.goalStep.ink }

    static var metricSleep: Color { DotRole.sleep.ink }
    static var metricRHR: Color { DotRole.pulse.ink }
    static var metricHRV: Color { DotRole.hrv.ink }
    static var metricCalories: Color { DotRole.energy.ink }
    static var metricActiveCals: Color { DotRole.energy.ink }
    static var metricProtein: Color { DotRole.protein.ink }
    static var metricCarbs: Color { DotRole.goalStep.ink }
    static var metricFat: Color { DotRole.sleep.ink }
    static var metricSteps: Color { DotRole.training.ink }

    static var readinessGreen: Color { AtlasDesign.Ink.success }
    static var readinessYellow: Color { AtlasDesign.Ink.caution }
    static var readinessRed: Color { AtlasDesign.Ink.warning }

    // MARK: - Typography
    enum Font {
        /// Scales a system font with the Dynamic Type curve appropriate to its
        /// visual role while preserving Atlas's existing default-size hierarchy.
        private static func scaled(
            _ size: CGFloat,
            weight: UIFont.Weight,
            design: UIFontDescriptor.SystemDesign,
            relativeTo textStyle: UIFont.TextStyle
        ) -> SwiftUI.Font {
            let descriptor = UIFont.systemFont(ofSize: size, weight: weight)
                .fontDescriptor
                .withDesign(design) ?? UIFont.systemFont(ofSize: size, weight: weight).fontDescriptor
            let base = UIFont(descriptor: descriptor, size: size)
            return SwiftUI.Font(UIFontMetrics(forTextStyle: textStyle).scaledFont(for: base))
        }

        private static func relativeStyle(for size: CGFloat) -> UIFont.TextStyle {
            switch size {
            case 44...: return .largeTitle
            case 28..<44: return .title1
            case 22..<28: return .title2
            case 19..<22: return .title3
            case 17..<19: return .body
            case 15..<17: return .callout
            case 13..<15: return .footnote
            default: return .caption2
            }
        }

        /// Headings and numbers. Large ones are light with digits of one width, the rest is never heavier than semibold.
        static func rounded(_ size: CGFloat, weight: UIFont.Weight = .regular) -> SwiftUI.Font {
            let calm = size >= 30 ? UIFont.Weight.light : weight.rawValue > UIFont.Weight.semibold.rawValue ? .semibold : weight
            let font = scaled(size, weight: calm, design: .default, relativeTo: relativeStyle(for: size))
            return size >= 24 ? font.monospacedDigit() : font
        }

        /// Body, captions and labels.
        static func body(_ size: CGFloat, weight: UIFont.Weight = .regular) -> SwiftUI.Font {
            scaled(size, weight: weight, design: .default, relativeTo: relativeStyle(for: size))
        }

        // Named scales
        static var heroNumber: SwiftUI.Font   { rounded(64, weight: .bold) }
        static var largeNumber: SwiftUI.Font  { rounded(48, weight: .bold) }
        static var mediumNumber: SwiftUI.Font { rounded(32, weight: .semibold) }
        static var smallNumber: SwiftUI.Font  { rounded(24, weight: .semibold) }

        static var title: SwiftUI.Font    { rounded(28, weight: .bold) }
        static var title2: SwiftUI.Font   { rounded(22, weight: .semibold) }
        static var headline: SwiftUI.Font { rounded(17, weight: .semibold) }
        static var bodyText: SwiftUI.Font { body(17) }
        static var callout: SwiftUI.Font  { body(15) }
        static var caption: SwiftUI.Font  { body(13) }
        static var micro: SwiftUI.Font    { body(11, weight: .medium) }
    }

    // MARK: - Spacing
    enum Spacing {
        static let xxs: CGFloat = 4
        static let xs: CGFloat  = 8
        static let sm: CGFloat  = 12
        static let md: CGFloat  = 16
        static let lg: CGFloat  = 24
        static let xl: CGFloat  = 32
        static let xxl: CGFloat = 48
    }

    // MARK: - Corner Radius
    enum Radius {
        static let sm: CGFloat  = 10
        static let md: CGFloat  = 16
        static let lg: CGFloat  = 24
        static let xl: CGFloat  = 32
        static let pill: CGFloat = 999
    }
}

// MARK: - Color Hex Init
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch hex.count {
        case 6:
            (r, g, b, a) = (int >> 16, int >> 8 & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (0, 0, 0, 255)
        }
        self.init(
            .sRGB,
            red:   Double(r) / 255,
            green: Double(g) / 255,
            blue:  Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

// MARK: - Haptics

@MainActor
enum Haptics {
    /// Light tap — selection, small UI acknowledgement
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    /// Medium impact — completing a workout set, filling a grid box
    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
    /// Heavy impact — hitting a PR
    static func heavy() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }
    /// Notification success — workout saved successfully
    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
    /// Selection tick — tab bar change
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }
}

// MARK: - View Modifiers

extension View {
    func atlasBackground() -> some View { atlasRoom() }

    /// A group on the older pages: one flat, light sheet without glass, border or shadow.
    func atlasCard(_ radius: CGFloat = Theme.Radius.lg) -> some View {
        background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
