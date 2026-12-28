import SwiftUI

/// What changed since the version this person used last, on one page.
struct WhatsNewView: View {
    let release: WhatsNewRelease
    let onDone: () -> Void

    var body: some View {
        AtlasSheet("What’s New", subtitle: "Atlas \(release.version)", done: "Close") {
            DotView(picture: .sample(Look.shared.palette), lightsUp: true).frame(maxWidth: .infinity, maxHeight: 210).accessibilityHidden(true)
            VStack(spacing: 0) {
                ForEach(release.features) { feature in
                    HStack(alignment: .top, spacing: AtlasDesign.Space.related) {
                        PartBadge(role: feature.role, symbol: feature.systemImage)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.title).font(.body.weight(.medium))
                            Text(feature.detail).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                    .padding(.vertical, AtlasDesign.Space.related)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) { Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5) }
                    .accessibilityElement(children: .combine)
                }
            }
            Button("Open Atlas", action: onDone).buttonStyle(AtlasActionStyle(emphasis: .primary))
        }
    }
}
