import SwiftUI

/// Says or writes what is being trained, while the session runs. Atlas shows what it understood before anything is added.
struct SaySetsSheet: View {
    let stores: AthleteStores
    let logger: WorkoutLoggerService
    @Binding var details: [UUID: SetDetails]
    /// The first exercise that changed, so the page can turn to it.
    let added: (UUID) -> Void
    @State private var words = ""
    @State private var found: [AskWorkout.Lift] = []
    @State private var isReading = false
    @State private var isAdding = false
    @State private var needsConsent = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AtlasPage {
                AtlasPanel {
                    HStack(alignment: .top, spacing: 0) {
                        TextField("Such as bench press 3x8 at \(stores.strength.unit == .kg ? "60" : "135"), then dips", text: $words, axis: .vertical).font(.title3).lineLimit(2...6).focused($isTyping).padding(.vertical, 9).accessibilityIdentifier("say.words")
                        DictationButton(text: $words) { Task { await read() } }.labelStyle(TapIcon()).font(.headline).buttonStyle(PressStyle())
                    }
                }
                if found.isEmpty {
                    Text("A name alone adds the exercise. With sets, reps and weight it logs them too.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                } else {
                    AtlasBox("Atlas understood") {
                        RowStack {
                            ForEach(found) { lift in
                                HStack(spacing: 0) {
                                    AtlasRow(lift.name, detail: summary(lift)) { PartBadge(role: .training, symbol: ExerciseCatalog.kind(lift.name).symbol) }
                                    Button("Leave out \(lift.name)", systemImage: "xmark") { withAnimation(.smooth(duration: 0.2)) { found.removeAll { $0.id == lift.id } } }.labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary).buttonStyle(PressStyle())
                                }
                            }
                        }
                    }
                }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
                if found.isEmpty {
                    Button(isReading ? "Reading" : "Read it") { Task { await read() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isReading)).disabled(words.trimmed.isEmpty || isReading).accessibilityIdentifier("say.read")
                } else {
                    Button(isAdding ? "Adding" : "Add to the session") { Task { await add() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isAdding)).disabled(isAdding).accessibilityIdentifier("say.add")
                }
            }
            .navigationTitle("Say or write it").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onChange(of: words) { _, _ in if !found.isEmpty { found = [] } }
            .onAppear { isTyping = true }
            .alert("Send this to Claude?", isPresented: $needsConsent) {
                Button("Allow and send") {
                    stores.ask.allow(asking: true)
                    Task { await read() }
                }
                Button("Not now", role: .cancel) {}
            } message: { Text("This phone can’t read this one alone. Atlas sends your words and the names of your exercises to Claude, an AI service made by Anthropic. It sends no name and no email address. The same yes covers the Atlas chat, which sends your messages and the training and food numbers they need. Short lines such as “squat 3x8 at 60” are read on this phone.") }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private func summary(_ lift: AskWorkout.Lift) -> String {
        guard !lift.sets.isEmpty else { return "No sets yet" }
        var parts: [(text: String, count: Int)] = []
        for set in lift.sets {
            let what = set.reps.map { "\($0)" } ?? set.seconds.map { "\($0) s" } ?? "", text = set.kg.map { "\(what) at \(stores.strength.displayMass($0))" } ?? what
            if parts.last?.text == text { parts[parts.count - 1].count += 1 } else { parts.append((text, 1)) }
        }
        return parts.map { "\($0.count) × \($0.text)" }.joined(separator: ", ")
    }

    private func read() async {
        guard !isReading, !words.trimmed.isEmpty else { return }
        problem = nil
        if let lifts = stores.ask.liftsOnPhone(words) { show(lifts); return }
        guard stores.ask.askingAllowed != nil else { needsConsent = true; return }
        isReading = true
        defer { isReading = false }
        do {
            let lifts = try await stores.ask.lifts(words)
            if lifts.isEmpty { problem = "No exercise found in this. Name it with its sets and reps, such as dips 3x10." } else { show(lifts) }
        } catch { problem = AskWords.failure(error as? AskStore.Failure ?? .unavailable) }
    }

    private func show(_ lifts: [AskWorkout.Lift]) {
        isTyping = false
        withAnimation(.smooth(duration: 0.25)) { found = lifts }
        HapticPlayer.shared.play(.tick)
    }

    private func add() async {
        (isAdding, problem) = (true, nil)
        defer { isAdding = false }
        do {
            let known = Set(logger.exercises.map(\.id)), counts = Dictionary(logger.exercises.map { ($0.id, $0.sets.count) }, uniquingKeysWith: { first, _ in first })
            details.merge(try await logger.add(found, for: stores.account)) { _, new in new }
            HapticPlayer.shared.play(.confirm)
            if let first = logger.exercises.first(where: { !known.contains($0.id) || counts[$0.id] != $0.sets.count }) { added(first.id) }
            dismiss()
        } catch { problem = "Couldn’t look up the exercises. Check your connection and try again. Your text is still here." }
    }
}
