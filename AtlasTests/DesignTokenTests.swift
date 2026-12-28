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

    /// Every word has to be readable in the darkest corner of the background, with both color sets and in gray.
    @Test func contrast() {
        for colors in ColorSet.allCases {
            let palette = DotPalette(colors: colors)
            for tones in [palette.room, DotPalette.grayRoom] {
                for corner in [tones.base, tones.light, tones.shade, tones.cool] {
                    for word in [Tone.ink, AtlasDesign.Ink.secondaryTone] { #expect(word.contrast(with: corner) >= 4.5) }
                }
            }
            for role in DotRole.allCases { #expect(palette.text(role).contrast(with: palette.room.shade) >= 4.5, "\(role)") }
        }
        #expect(AtlasDesign.Ink.supporting(.increased) == AtlasDesign.Ink.primary)
        #expect(AtlasDesign.Ink.boundary(.increased) == AtlasDesign.Ink.primary)
    }
}
