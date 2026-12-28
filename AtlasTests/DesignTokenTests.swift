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

    /// The words on every background are in `BackdropTests`.
    @Test func `Increase Contrast turns smaller words and edges into full ink`() {
        #expect(AtlasDesign.Ink.supporting(.increased) == AtlasDesign.Ink.primary)
        #expect(AtlasDesign.Ink.boundary(.increased) == AtlasDesign.Ink.primary)
    }
}
