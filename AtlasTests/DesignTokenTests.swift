import SwiftUI
import Testing
import UIKit
@testable import Atlas

@MainActor
struct DesignTokenTests {
    @Test func controlGeometry() {
        #expect(AtlasDesign.Layout.control >= AtlasDesign.Layout.hit)
        #expect(AtlasDesign.Layout.hit >= 44)
        #expect(AtlasDesign.Layout.gutter(for: .regular) > AtlasDesign.Layout.gutter(for: .compact))
        #expect(AtlasDesign.Layout.formWidth < AtlasDesign.Layout.readingWidth)
        #expect(AtlasDesign.expansion(reducedMotion: true) == nil)
    }

    @Test func adaptiveContrast() throws {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.accessibilityContrast = contrast }
                func luminance(_ color: Color) throws -> CGFloat {
                    let native = UIColor(color).resolvedColor(with: traits)
                    var white: CGFloat = 0, alpha: CGFloat = 0
                    try #require(native.getWhite(&white, alpha: &alpha))
                    #expect(alpha == 1)
                    return white
                }
                let text = try luminance(AtlasDesign.Ink.primary)
                let canvas = try luminance(AtlasDesign.Ink.background)
                #expect(abs(text - canvas) > 0.9)
                #expect(try luminance(AtlasDesign.Ink.supporting(.increased)) == text)
                #expect(try luminance(AtlasDesign.Ink.boundary(.increased)) == text)
            }
        }
    }
}
