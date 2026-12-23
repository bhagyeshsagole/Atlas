import SwiftUI
import UIKit

// MARK: - Atlas Design System
// Apple Fitness-inspired dark theme.
// Pure black background, dark gray cards, metric-specific accent colors.

enum Theme {

    // MARK: - Background
    static let background             = Color.black
    static let cardBackground         = Color(hex: "1C1C1E")
    static let cardBackgroundElevated = Color(hex: "2C2C2E")
    static let surfaceGlass           = Color.clear

    // MARK: - Accents
    static let accent         = Color(hex: "0A84FF")   // System blue (primary action)
    static let accentRunning  = Color(hex: "0A84FF")   // Blue for running
    static let accentLifting    = Color(hex: "30D158")   // Green for lifting
    static let accentStretching = Color(hex: "BF5AF2")   // Purple for stretching
    static let accentClimbing   = Color(hex: "C8A97E")   // Tan for bouldering/climbing
    static let accentSecondary  = Color.white

    // MARK: - Metric Colors
    static let metricSleep    = Color(hex: "64D2FF")   // Cyan — sleep
    static let metricRHR      = Color(hex: "FF375F")   // Pink — resting heart rate
    static let metricHRV      = Color(hex: "BF5AF2")   // Purple — HRV
    static let metricCalories   = Color(hex: "FF3B30")   // Red — calories
    static let metricActiveCals = Color(hex: "FF9F0A")  // Orange — active calories
    static let metricProtein    = Color(hex: "30D158")   // Green — protein
    static let metricCarbs      = Color(hex: "FF9F0A")   // Orange — carbohydrates
    static let metricFat        = Color(hex: "BF5AF2")   // Purple — fat
    static let metricSteps      = Color(hex: "64D2FF")   // Cyan — steps

    // MARK: - Readiness
    static let readinessGreen  = Color(hex: "30D158")  // System green
    static let readinessYellow = Color(hex: "FFD60A")  // System yellow
    static let readinessRed    = Color(hex: "FF375F")  // System pink/red

    // MARK: - Text
    static let textPrimary   = Color.white
    static let textSecondary = Color(hex: "8E8E93")
    static let textTertiary  = Color(hex: "636366")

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

        /// SF Pro Rounded — headings, large numbers, hero displays.
        static func rounded(_ size: CGFloat, weight: UIFont.Weight = .regular) -> SwiftUI.Font {
            scaled(size, weight: weight, design: .rounded, relativeTo: relativeStyle(for: size))
        }

        /// SF Pro — body, captions, labels.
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

/// Pure black full-screen background
struct AtlasBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.background.ignoresSafeArea())
    }
}

extension View {
    func atlasBackground() -> some View {
        modifier(AtlasBackground())
    }
}
