import SwiftUI

/// Apple Health with everything that writes into it, such as an Apple Watch or a ring.
struct DeviceSettings: View {
    let account: UUID
    @State private var isAsking = false
    @State private var failed = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        AtlasPage {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                Text(lead).font(.title3).fixedSize(horizontal: false, vertical: true)
                if HealthKitService.shared.isAvailable {
                    Button("Ask for access again") {
                        isAsking = true
                        Task {
                            defer { isAsking = false }
                            do { try await HealthKitService.shared.requestAuthorization(); failed = false } catch { failed = true }
                        }
                    }
                    .buttonStyle(AtlasActionStyle(emphasis: .secondary, showsProgress: isAsking)).disabled(isAsking)
                    if failed { Label("Couldn’t open Apple Health. Try again.", systemImage: "exclamationmark.triangle").font(.footnote) }
                    Text("iOS asks only once for each kind of data. To change an answer, open the Health app, tap your picture, then Apps, then Atlas.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                    Button { openURL(URL(string: "x-apple-health://")!) } label: { AtlasRow("Open Apple Health", opens: true) }.buttonStyle(PressStyle())
                }
            }
            if let stores = AthleteSession.shared.stores, stores.account == account {
                AtlasSection("Today’s readings") { VStack(spacing: 0) { VitalLinks(model: stores.recovery, now: .now, editable: stores.sharing.scope.canEdit) } }
                AtlasSection("When two devices disagree") {
                    NavigationLink { SleepSourcePage(stores: stores) } label: { AtlasRow("Whose night counts", detail: "Apple Watch, WHOOP or another device", opens: true) }.buttonStyle(PressStyle())
                }
            }
        }
        .navigationTitle("Apple Health and devices").navigationBarTitleDisplayMode(.inline)
    }

    /// iOS never tells an app whether it may read, so only arriving data counts as connected.
    private var lead: String {
        guard HealthKitService.shared.isAvailable else { return "This device has no Apple Health." }
        guard let stores = AthleteSession.shared.stores, stores.account == account else { return "Atlas reads sleep, heart and training data from Apple Health." }
        let kinds = Vital.allCases.count { !stores.recovery.sources(of: $0).isEmpty }
        return kinds == 0 ? "No readings have arrived from Apple Health yet." : "\(kinds) of \(Vital.allCases.count) kinds of readings arrive."
    }
}
