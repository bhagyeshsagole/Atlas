import SwiftUI

/// Entries to check: what they add to the day, each one with its numbers, and one button that saves them.
struct EntriesView: View {
    let stores: AthleteStores
    let answer: AskAnswer
    let open: (DayForm) -> Void
    @State private var editing: AskEntry?
    @State private var isSaving = false
    @State private var problem: String?
    @State private var wave = 0

    private var ask: AskStore { stores.ask }
    private var waiting: [AskEntry] { answer.entries.filter { !ask.saved.contains($0.id) } }
    private var ready: [AskEntry] { waiting.filter { !$0.isOpen } }

    var body: some View {
        let isSaved = waiting.isEmpty
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            Text(isSaved ? "Saved" : waiting.count == 1 ? "Check this entry" : "Check these entries").font(.title3).contentTransition(.opacity).accessibilityAddTraits(.isHeader)
            day
            VStack(spacing: 0) { ForEach(answer.entries) { row($0) } }
            if !isSaved {
                if waiting.contains(where: { $0.kind == .food }) { Text("The numbers for food are estimates. Tap one to change it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
                Button(title) { Task { await save() } }
                    .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving)).disabled(ready.isEmpty || isSaving).accessibilityIdentifier("ask.save")
            }
        }
        .sheet(item: $editing) { entry in EntryEditor(stores: stores, entry: entry) { ask.change($0) } }
    }

    private var title: String { problem != nil ? "Try again" : ready.count > 1 ? "Save \(ready.count) entries" : waiting.count > 1 && ready.count == 1 ? "Save 1 entry" : "Save this entry" }

    /// What the entries change. The pentagon when they fill a part of the day, and a picture of the entry itself when they don't.
    @ViewBuilder private var day: some View {
        if let first = answer.entries.first {
            let shape = stores.days.shape(on: first.day), isSaved = waiting.isEmpty
            if let shape, !shape.added(by: answer.entries).isEmpty {
                VStack(spacing: AtlasDesign.Space.tight) {
                    DotView(picture: .adding(shape.added(by: waiting), to: shape, body: stores.days.body(on: first.day), palette: Look.shared.palette), wave: wave)
                        .frame(maxWidth: .infinity, maxHeight: 150)
                        .accessibilityElement().accessibilityAddTraits(.isImage)
                        .accessibilityLabel(shape.corners.map(\.spoken).joined(separator: ". "))
                    if isSaved { Text(shape.words(isPast: !Calendar.current.isDateInToday(first.day), taps: false)).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary).multilineTextAlignment(.center) }
                }
                .frame(maxWidth: .infinity)
            } else { EntryPicture(stores: stores, entries: answer.entries, isSaved: isSaved) }
        }
    }

    // MARK: - One entry

    @ViewBuilder private func row(_ entry: AskEntry) -> some View {
        let isSaved = ask.saved.contains(entry.id)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: isSaved ? AtlasDesign.Space.related : 0) {
                Button { editing = entry } label: {
                    AtlasRow(AskWords.title(entry), detail: AskWords.detail(entry), value: AskWords.value(entry, stores)) { PartBadge(role: entry.kind.role, symbol: isSaved ? "checkmark" : entry.kind.symbol) }
                }
                .buttonStyle(PressStyle()).allowsHitTesting(!isSaved).accessibilityHint(isSaved ? "" : "Opens the entry to change it").accessibilityAddTraits(isSaved ? .isStaticText : [])
                if !isSaved {
                    Button("Remove \(AskWords.title(entry))", systemImage: "xmark") { withAnimation(.smooth(duration: 0.24)) { ask.drop(entry.id) } }.labelStyle(TapIcon()).buttonStyle(PressStyle())
                } else if entry.kind != .weight {
                    Button("Undo") { Task { await undo(entry) } }.font(.subheadline.weight(.medium)).foregroundStyle(AtlasDesign.Ink.link).buttonStyle(WordsStyle(isBesideHeading: true))
                        .accessibilityLabel("Undo \(AskWords.title(entry))")
                }
            }
            if case .workout(let workout) = entry.what { WorkoutLines(stores: stores, workout: workout) }
            if !isSaved { gap(entry) }
        }
    }

    /// The one question that has to be answered before an entry can be saved.
    @ViewBuilder private func gap(_ entry: AskEntry) -> some View {
        switch entry.what {
        case .night(nil):
            asks("How long did you sleep?") {
                ForEach([5.0, 6, 6.5, 7, 7.5, 8, 9], id: \.self) { hours in Button(Words.hours(hours)) { set(entry) { $0.what = .night(hours: hours) } } }
            }
        case .workout(let workout):
            switch workout.gap {
            case .duration:
                asks(AskWords.gap(.duration)) {
                    ForEach([20, 30, 45, 60, 75, 90], id: \.self) { minutes in
                        Button(Words.minutes(minutes)) { set(entry) { var next = workout; next.seconds = minutes * 60; $0.what = .workout(next) } }
                    }
                    Button("Another time") { editing = entry }
                }
            case let gap?: asks(AskWords.gap(gap)) { Button("Fill it in") { editing = entry } }
            case nil: EmptyView()
            }
        default: EmptyView()
        }
    }

    private func asks(_ question: String, @ViewBuilder _ answers: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(question).font(.subheadline.weight(.medium))
            ChipFlow { answers() }.buttonStyle(ChipStyle())
        }
        .padding(.vertical, AtlasDesign.Space.related)
    }

    private func set(_ entry: AskEntry, _ edit: (inout AskEntry) -> Void) {
        var next = entry
        edit(&next)
        ask.change(next)
        HapticPlayer.shared.play(.tick)
    }

    private func save() async {
        (isSaving, problem) = (true, nil)
        defer { isSaving = false }
        do {
            try await ask.confirm(ready)
            HapticPlayer.shared.play(.confirm)
            wave += 1
        } catch {
            problem = error as? AskStore.Failure == .offline ? "This workout has an exercise that is new to Atlas, and adding it needs a connection. Your entry is still here." : "Couldn’t save this. Your entry is still here."
        }
    }

    private func undo(_ entry: AskEntry) async {
        do { try await ask.undo(entry); problem = nil } catch { problem = "Couldn’t take this out of your log. Check your connection and try again." }
    }
}

/// The sets as dots, one for each rep, and the climbs in words.
struct WorkoutLines: View {
    let stores: AthleteStores
    let workout: AskWorkout

    var body: some View {
        if !workout.lifts.isEmpty || !workout.climbs.isEmpty {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                ForEach(workout.lifts) { lift in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(lift.name).font(.subheadline.weight(.medium))
                        Text(AskWords.sets(lift, stores)).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                        if lift.sets.allSatisfy({ ($0.reps ?? 0) > 0 }), lift.sets.compactMap(\.reps).reduce(0, +) <= 120 {
                            DotView(picture: .sets(lift.sets.map { .init(kg: $0.kg ?? 0, reps: $0.reps ?? 1) }, hues: (.goalStep, .training), least: 1, palette: Look.shared.palette)).frame(maxWidth: 260, maxHeight: 44, alignment: .leading).accessibilityHidden(true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                ForEach(workout.climbs) { Text(AskWords.climb($0)).font(.subheadline) }
            }
            .padding(.vertical, AtlasDesign.Space.related).padding(.leading, 46)
        }
    }
}
