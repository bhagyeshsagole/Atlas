import SwiftUI

extension String {
    var athleteTitle: String {
        let words = replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst().lowercased()
    }
}

struct DayJournal: View {
    let stores: AthleteStores
    /// The day the journal opens on. Today without one.
    var start: Date?
    @Environment(\.dismiss) private var dismiss
    @State private var day = Date()
    @State private var editing: JournalTag?
    @State private var deleting: JournalTag?
    @State private var failed: JournalTag?

    private var journal: JournalStore { stores.journal }
    private var tags: [JournalTag] {
        let counts = Dictionary(grouping: journal.state.value ?? [], by: \.tag).mapValues(\.count)
        return JournalTag.allCases.sorted { counts[$0, default: 0] > counts[$1, default: 0] }
    }

    var body: some View {
        AtlasPage {
            DatePicker("Day", selection: $day, in: ...Date.now, displayedComponents: .date)
            if case .failed(.notDeployed) = journal.state {
                Text("The journal isn’t available yet.").font(.title3)
            } else if case .failed = journal.state {
                LoadRetry("Couldn’t load your journal.") { await journal.load() }
            } else if case .loading = journal.state {
                ProgressView("Loading journal")
            } else {
                if case .offline = journal.state { Text("Offline. Entries stay on this device until you reconnect.").font(.footnote) }
                if case .stale(_, let date) = journal.state { Text("Last updated \(date.formatted())").font(.footnote) }
                AtlasSection("What happened?") {
                    ChipFlow {
                        ForEach(tags) { tag in
                            let isOn = journal.entries(on: day).contains { $0.tag == tag }
                            Button(tag.rawValue.athleteTitle) {
                                if isOn { remove(tag) } else {
                                    journal.set(.init(day: day, tag: tag))
                                    HapticPlayer.shared.play(.tick)
                                }
                            }
                            .buttonStyle(ChipStyle(isOn: isOn))
                            .contextMenu { Button("Edit details") { editing = tag } }
                            .accessibilityAction(named: "Edit details") { editing = tag }
                        }
                    }
                    if let failed { Button("Couldn’t remove \(failed.rawValue.athleteTitle.lowercasedFirst). Try again") { remove(failed) }.font(.footnote) }
                }
                let entries = journal.entries(on: day)
                if !entries.isEmpty {
                    AtlasSection("Details") {
                        VStack(spacing: 0) {
                            ForEach(entries, id: \.tag) { entry in
                                let detail = [entry.region?.rawValue.athleteTitle, entry.note].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", ")
                                Button { editing = entry.tag } label: { AtlasRow(entry.tag.rawValue.athleteTitle, detail: detail.isEmpty ? "Add a strength, a body part or a note" : detail, value: entry.level.map { "\($0) of 5" }, opens: true) }.buttonStyle(PressStyle())
                            }
                        }
                    }
                }
                Button(entries.isEmpty ? "Nothing to add" : "Finish entry") {
                    journal.finish(day)
                    HapticPlayer.shared.play(.confirm)
                    dismiss()
                }
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
                NavigationLink { JournalPatterns(stores: stores) } label: { AtlasRow("What follows these days", detail: "Compares mornings with and without a tag", opens: true) }.buttonStyle(PressStyle())
            }
        }
        .disabled(deleting != nil || !stores.sharing.scope.canEdit)
        .navigationTitle("Journal").navigationBarTitleDisplayMode(.inline)
        .onAppear { if let start, Calendar.current.isDateInToday(day) { day = min(start, .now) } }
        .sheet(item: $editing) { tag in
            JournalNote(entry: journal.entries(on: day).first { $0.tag == tag } ?? JournalEntry(day: day, tag: tag)) { journal.set($0) }.presentationDetents([.medium, .large])
        }
    }

    private func remove(_ tag: JournalTag) {
        deleting = tag
        Task {
            defer { deleting = nil }
            do {
                try await journal.remove(tag, on: day)
                failed = nil
                HapticPlayer.shared.play(.tick)
            } catch { failed = tag }
        }
    }
}

private struct JournalNote: View {
    @State var entry: JournalEntry
    let save: (JournalEntry) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AtlasForm {
                Picker("How strong", selection: $entry.level) {
                    Text("None").tag(nil as Int?)
                    ForEach(1...5, id: \.self) { Text("\($0)").tag(Optional($0)) }
                }
                Picker("Body part", selection: $entry.region) {
                    Text("None").tag(nil as BodyRegion?)
                    ForEach(BodyRegion.allCases) { Text($0.rawValue.athleteTitle).tag(Optional($0)) }
                }
                TextField("Note", text: Binding(get: { entry.note ?? "" }, set: { entry.note = $0 }), axis: .vertical)
            }
            .navigationTitle(entry.tag.rawValue.athleteTitle).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save(entry); dismiss() } }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
}
