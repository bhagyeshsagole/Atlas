import SwiftUI

extension Discipline {
    var displayTitle: String {
        switch self {
        case .ropeClimbing: "Rope climbing"
        default: rawValue.capitalizedFirst
        }
    }
}

struct SportsSettings: View {
    let today: TodayStore
    var body: some View {
        AtlasForm {
            Section {
                ForEach(Discipline.allCases) { sport in
                    Toggle(sport.displayTitle, isOn: Binding(get: {
                        today.disciplines.chosen.contains(sport)
                    }, set: { on in
                        if !on && today.disciplines.chosen == [sport] {
                            showAll()
                        } else {
                            today.set(sport, on: on)
                        }
                        HapticPlayer.shared.play(.tick)
                    }))
                }
                Button("Show all sports", action: showAll)
                    .disabled(today.disciplines == .all)
            } footer: {
                Text("Choose what appears on Today, in quick log and under Progress. History and search keep every sport. Triathlon includes swimming, cycling and running. Turn off the last sport to show all of them.")
            }
        }
        .navigationTitle("Sports you do")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func showAll() {
        for sport in Discipline.allCases { today.set(sport, on: true) }
    }
}

struct HealthAnalysisControl: View {
    let account: UUID
    @State private var date: Date?

    init(account: UUID) {
        self.account = account
        _date = State(initialValue: AIHealthConsent.date(for: account))
    }

    var body: some View {
        Section {
            Toggle("Use health data in written summaries", isOn: Binding(get: { date != nil }, set: { granted in
                AIHealthConsent.set(granted, for: account)
                date = AIHealthConsent.date(for: account)
                HapticPlayer.shared.play(.confirm)
            }))
        } footer: {
            Text("Claude, an AI service made by Anthropic, writes the note for today and the summaries under your statistics. With this on, they may use your average sleep, resting pulse and HRV." + (date.map { " Allowed on \($0.formatted(date: .abbreviated, time: .omitted))." } ?? ""))
        }
    }
}

struct ChangesStatus: View {
    let sync: SyncStore

    var body: some View {
        if sync.isWaitingForServer {
            Label("Saved here until the server supports these changes.", systemImage: "clock")
        } else if !sync.refused.isEmpty {
            Label("Some changes need your attention.", systemImage: "exclamationmark.triangle")
        } else if sync.waiting > 0 {
            Label("Waiting to send \(sync.waiting) \(sync.waiting == 1 ? "change" : "changes")", systemImage: "clock")
        } else if sync.isOffline {
            Label("Offline", systemImage: "wifi.slash")
        }
    }
}

struct WaitingChanges: View {
    let sync: SyncStore
    @State private var deleting: SyncStore.Refused?

    var body: some View {
        AtlasList {
            Section {
                if sync.waiting == 0 && sync.refused.isEmpty && !sync.isOffline {
                    Label("No changes waiting", systemImage: "checkmark")
                } else {
                    ChangesStatus(sync: sync)
                    if sync.waiting > 0 {
                        LabeledContent("Saved on this device", value: sync.waiting.formatted())
                        Button("Try sending again") { sync.resume() }
                    }
                }
            }
            if !sync.refused.isEmpty {
                Section("Couldn’t save to your account") {
                    ForEach(sync.refused) { row in
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                            Text(row.table.replacingOccurrences(of: "_", with: " ").capitalized)
                                .font(.headline)
                            Text("The server didn’t accept this change. Your entry is still on this device.")
                            Button("Try again") { sync.retry(row.id) }
                            Button("Discard change", role: .destructive) { deleting = row }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
        }
        .navigationTitle("Waiting changes")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Stop trying to send this change?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { row in
            Button("Discard change", role: .destructive) { sync.discard(row.id) }
            Button("Keep change", role: .cancel) {}
        }
    }
}

struct FeelSettings: View {
    @State private var feedback = HapticPlayer.shared.isOn
    @State private var awake = ScreenAwake.shared.isAllowed

    var body: some View {
        AtlasForm {
            Section {
                Toggle("Haptics", isOn: $feedback)
                    .onChange(of: feedback) { _, on in HapticPlayer.shared.isOn = on }
            } footer: {
                Text("Timer cues and warnings still use haptics.")
            }
            Toggle("Keep screen on during training", isOn: $awake)
                .onChange(of: awake) { _, on in ScreenAwake.shared.isAllowed = on }
        }
        .navigationTitle("Feel").navigationBarTitleDisplayMode(.inline)
    }
}
