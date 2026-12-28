import SwiftUI

/// One of the ten states a page can be in, always with words for what is missing.
struct AthleteState<Value, Content: View, Empty: View>: View {
    let state: ViewState<Value>
    let name: String
    let retry: @MainActor () async -> Void
    @ViewBuilder let content: (Value) -> Content
    @ViewBuilder let empty: () -> Empty

    @ViewBuilder var body: some View {
        switch state {
        case .loading:
            DotView(picture: .bar(0, .training, dots: 28, rows: 6, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 110).accessibilityElement().accessibilityLabel("Loading \(name)")
        case .ready(let value):
            content(value)
        case .estimated(let value, let estimate):
            content(value)
            DisclosureGroup("How Atlas estimates this") {
                if let low = estimate.low, let high = estimate.high {
                    Text("Range from \(low.formatted()) to \(high.formatted())")
                }
                Text(estimate.method).frame(maxWidth: .infinity, alignment: .leading)
            }.font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).multilineTextAlignment(.leading)
        case .offline(let value):
            if let value { content(value) }
            LoadRetry("Offline. Couldn’t update \(name).", action: retry)
        case .stale(let value, let date):
            content(value)
            Label("As of \(date.formatted())", systemImage: "clock").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        case .insufficientData(let days, let needed):
            if days >= needed {
                Text("No new readings for \(name) today.")
            } else {
                Text("\(days) of \(needed) days recorded. Atlas needs \(max(needed - days, 0)) more days for \(name).")
            }
        case .empty, .permissionDenied:
            empty()
        case .pendingApproval(let person):
            Text("Waiting for \(person) to respond.")
        case .failed(.notDeployed):
            Text("This feature isn’t available yet.")
        case .failed(.needsSetup(let service)):
            Text("Atlas needs a connection to \(service) first.")
        case .failed(let problem):
            LoadRetry(problem == .signedOut ? "Sign in again to see \(name)." : "Couldn’t load \(name).", action: retry)
        }
    }
}
