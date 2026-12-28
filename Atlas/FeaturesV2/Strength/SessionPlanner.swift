import SwiftUI

/// A session before it starts: described to Atlas or picked by hand, then changed until it fits.
struct SessionPlanner: View {
    let stores: AthleteStores
    /// Opens the session. The page that shows this one decides how.
    let start: @MainActor (WorkoutLoggerService) -> Void
    @State private var plan: RoutinePlan?
    @State private var words = ""
    @State private var isPlanning = false
    @State private var isSaved = false
    @State private var needsConsent = false
    @State private var problem: String?
    @State private var turn = 0
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    init(stores: AthleteStores, exercises: [Exercise] = [], start: @escaping @MainActor (WorkoutLoggerService) -> Void) {
        (self.stores, self.start) = (stores, start)
        _plan = State(initialValue: exercises.isEmpty ? nil : Self.plan(exercises, stores))
    }

    /// Picked exercises with the sets and reps of the last time, or a usual start for a new one.
    static func plan(_ exercises: [Exercise], _ stores: AthleteStores) -> RoutinePlan {
        let items = exercises.map { exercise in
            let own = stores.strength.plan(for: exercise.id), last = own.last.filter(\.kind.isWorking)
            var target = SetTarget.usual(exercise.name)
            if let reps = last.first?.reps, reps > 0 { target = SetTarget(sets: min(last.count, 10), reps: reps) }
            return RoutinePlan.Item(name: exercise.name, muscle: exercise.muscle_group, target: target, rest: own.goal?.restSeconds ?? 90)
        }
        let sets = Dictionary(items.map { ($0.muscle, $0.target.sets) }, uniquingKeysWith: +)
        return RoutinePlan(title: SessionName.from(sets), items: items)
    }

    var body: some View {
        NavigationStack {
            AtlasPage {
                if let plan {
                    TextField("Name of the session", text: Binding { plan.title } set: { self.plan?.title = $0 }).font(AtlasDesign.TypeStyle.masthead).submitLabel(.done).accessibilityIdentifier("planner.name")
                    RoutineEditor(stores: stores, plan: Binding { self.plan ?? plan } set: { self.plan = $0; isSaved = false }, showsTitle: false, isSaved: isSaved, hasTools: true) { _ in isSaved = true }
                        .environment(\.startSession, SessionStart(place: "planner") { logger in
                            dismiss()
                            start(logger)
                        })
                } else {
                    VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                        Text("What do you want to train?").font(AtlasDesign.TypeStyle.masthead).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        Text("Name the muscles, the time you have or the exercises you like. Atlas picks exercises, sets and reps, and you change what you want.").font(.title3).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                }
                describe
            }
            .navigationTitle(plan == nil ? "Plan a session" : "Your session").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("Send this to Claude?", isPresented: $needsConsent) {
                Button("Allow and send") {
                    stores.ask.allow(asking: true)
                    Task { await ask() }
                }
                Button("Not now", role: .cancel) {}
            } message: { Text("To plan a session, Atlas sends your words, the exercises you do most, the muscles that aren’t rested yet and your gym’s equipment to Claude, an AI service made by Anthropic. It sends no name and no email address. The same yes covers the Atlas chat, which sends your messages and the training and food numbers they need. You can take this back under What Atlas may send.") }
            .interactiveDismissDisabled(plan != nil && !isSaved)
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    // MARK: - In words

    private var describe: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            AtlasPanel {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                    if plan != nil { Text("Change it in words").font(.headline) }
                    HStack(alignment: .top, spacing: 0) {
                        TextField(plan == nil ? "Such as a push day with dips, 45 minutes" : "Such as no overhead work today", text: $words, axis: .vertical).font(.title3).lineLimit(plan == nil ? 2...6 : 1...4).focused($isTyping).padding(.vertical, 9).accessibilityIdentifier("planner.words")
                        DictationButton(text: $words).labelStyle(TapIcon()).font(.headline).buttonStyle(PressStyle())
                    }
                }
            }
            if words.trimmed.isEmpty {
                ChipFlow {
                    ForEach(plan == nil ? ["Push, 45 minutes", "Pull", "Legs", "Upper body", "Full body, dumbbells only", "Jumps and speed"] : ["Make it shorter", "Use only dumbbells", "Add two jumps at the start"], id: \.self) { line in
                        Button(line) {
                            words = line
                            Task { await ask() }
                        }
                    }
                }
                .buttonStyle(ChipStyle()).disabled(isPlanning)
            }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.footnote) }
            if isPlanning || !words.trimmed.isEmpty {
                Button(isPlanning ? "Planning your session" : plan == nil ? "Plan it" : "Change it") { Task { await ask() } }
                    .buttonStyle(AtlasActionStyle(emphasis: plan == nil ? .primary : .secondary, showsProgress: isPlanning)).disabled(isPlanning).accessibilityIdentifier("planner.ask")
            }
        }
    }

    private func ask() async {
        guard !isPlanning, !words.trimmed.isEmpty else { return }
        isTyping = false
        guard stores.ask.askingAllowed != nil else { needsConsent = true; return }
        (isPlanning, problem) = (true, nil)
        defer { isPlanning = false }
        do {
            guard let planned = try await stores.ask.routine(words, current: plan) else {
                problem = "No session came back for this. Name the muscles or exercises you want, and the time you have."
                return
            }
            withAnimation(.smooth(duration: 0.3)) { (plan, words, isSaved) = (planned, "", false) }
            HapticPlayer.shared.play(.confirm)
        } catch { problem = AskWords.failure(error as? AskStore.Failure ?? .unavailable) }
    }
}
