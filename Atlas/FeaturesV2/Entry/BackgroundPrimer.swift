import SwiftUI

/// Offers the background once, after the facts about the person. The page itself shows what a tap does.
struct BackgroundPrimer: View {
    let stores: AthleteStores
    let onContinue: () -> Void
    @State private var hasPicked = false

    /// Someone who picked a background on another phone doesn't see this page.
    static func isNeeded(_ stores: AthleteStores?) -> Bool { stores != nil && stores?.preferences.background == nil }

    var body: some View {
        PermissionPage(picture: .sample(DotPalette(colors: stores.preferences.colors)), title: "Background",
                       introduction: "Pick the color behind every page. You can change this any time under Settings, Background.", keepsActions: true) {
            BackgroundTiles(preferences: stores.preferences) { hasPicked = true }
        } note: {
        } actions: {
            Button("Continue", action: onContinue).buttonStyle(AtlasActionStyle(emphasis: .primary)).accessibilityIdentifier("background.continue")
            Button("Skip for now", action: skip).buttonStyle(AtlasActionStyle(emphasis: .secondary)).accessibilityIdentifier("background.skip")
        }
    }

    /// Skipping also takes back what was only tried here.
    private func skip() {
        if hasPicked { stores.preferences.change { $0.background = nil } }
        onContinue()
    }
}
