import SwiftUI

/// One exercise of a running workout: the reps so far, what to do next and what happened last time.
struct ExercisePage: View {
    @Bindable var loggedEx: LoggedExercise
    let userId: UUID
    let logger: WorkoutLoggerService
    @Binding var details: [UUID: SetDetails]
    let onAddNote: () -> Void
    let onShowExercises: () -> Void

    @Environment(UserPreferences.self) private var prefs
    @Environment(\.openURL) private var openURL
    @State private var editing: LoggedSet?
    @State private var deletion: LoggedSet?
    @State private var savedNote: String?
    @State private var insight: String?
    @State private var insightDate: Date?
    @State private var isComparing = false
    @State private var insightError: String?

    init(loggedEx: LoggedExercise, userId: UUID, logger: WorkoutLoggerService, details: Binding<[UUID: SetDetails]>, onAddNote: @escaping () -> Void, onShowExercises: @escaping () -> Void) {
        (self.loggedEx, self.userId, self.logger, self.onAddNote, self.onShowExercises) = (loggedEx, userId, logger, onAddNote, onShowExercises)
        _details = details
    }

    private var exercise: Exercise { loggedEx.exercise }
    private var logged: [LoggedSet] { loggedEx.sets.filter(\.hasData) }
    private var last: SetHistory.Session? { logger.history[exercise.id]?.first }
    /// The set editor, plates and progress need the account's own stores.
    private var stores: AthleteStores? {
        guard logger.workoutType == "lift", let stores = AthleteSession.shared.stores, stores.account == userId, stores.sharing.scope.canEdit else { return nil }
        return stores
    }

    var body: some View {
        AtlasPage(spacing: 28, isClear: true) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).font(AtlasDesign.TypeStyle.masthead).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                    Text("\(exercise.muscleGroupDisplay), \(exercise.styleDisplay.lowercasedFirst)").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                DotView(picture: .reps(logged.map { ($0.reps ?? 0, $0.isWarmup) }, last: last?.sets.map { $0.reps ?? 0 } ?? [], palette: Look.shared.palette), lightsUp: true)
                    .frame(maxWidth: .infinity, maxHeight: 190)
                    .accessibilityElement().accessibilityLabel(meaning).accessibilityAddTraits(.isImage)
                if let target = loggedEx.target { planned(target) }
                if let stores { NextSetTarget(stores: stores, logger: logger, exercise: loggedEx, details: $details) }
                if let tip = logger.sessionTipCache[exercise.id] { Text(tip.text).font(.title3).fixedSize(horizontal: false, vertical: true) }
            }
            sets
            before
            if let stores { LiftSessionTools(stores: stores, logger: logger, exercise: loggedEx, details: $details) }
            more
            compare
        }
        .alert("Remove this set?", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }), presenting: deletion) { set in
            Button("Remove set", role: .destructive) { remove(set) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $editing) { set in
            if let stores { NavigationStack { SetEditor(stores: stores, logger: logger, exercise: loggedEx, details: $details, set: set) }.presentationBackground { AtlasRoom(isCalm: true) } }
        }
        .task(id: exercise.id) {
            (insight, insightDate) = (nil, nil)
            async let note = logger.fetchNote(for: exercise.id, userId: userId)
            async let cached = AIService.shared.fetchCachedExerciseInsight(exerciseId: exercise.id, userId: userId)
            savedNote = await note
            if let cached = await cached { (insight, insightDate) = (AIService.stripMarkdown(cached.content), cached.date) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .exerciseNoteDidSave)) { change in
            guard change.userInfo?["exerciseId"] as? UUID == exercise.id, let text = change.userInfo?["text"] as? String else { return }
            savedNote = text.isEmpty ? nil : text
        }
    }

    private var meaning: String {
        guard !logged.isEmpty else { return last == nil ? "No sets yet" : "No sets yet. The small dots show last time." }
        return "\(logged.count) \(logged.count == 1 ? "set" : "sets"): " + logged.map { "\($0.reps ?? 0)" }.joined(separator: ", ") + " reps"
    }

    /// What the routine asks for, and how much of it is done.
    private func planned(_ target: SetTarget) -> some View {
        let done = logged.count(where: { !$0.isWarmup }), each = target.seconds.map { " of \($0) s" } ?? target.reps.map { " of \($0)" } ?? ""
        return Label(done >= target.sets ? "All \(target.sets) planned sets are done" : "Planned: \(target.sets) \(target.sets == 1 ? "set" : "sets")\(each)" + (done > 0 ? ", \(target.sets - done) to go" : ""), systemImage: done >= target.sets ? "checkmark" : "list.bullet.clipboard")
            .font(.headline).accessibilityIdentifier("exercise.planned")
    }

    // MARK: - Sets

    @ViewBuilder private var sets: some View {
        if !logged.isEmpty {
            AtlasSection("Sets") {
                VStack(spacing: 0) { ForEach(Array(logged.enumerated()), id: \.element.id) { index, set in row(index, set) } }
            } more: { Button("Same again") { copy(above: logged.count) }.accessibilityHint("Logs the last set once more") }
        }
    }

    private func row(_ index: Int, _ set: LoggedSet) -> some View {
        HStack(spacing: 0) {
            Button { if stores != nil { editing = set } } label: {
                AtlasRow(name(set), detail: note(set)) { Text("\(index + 1)").font(.body.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary).frame(minWidth: 20) }
            }
            .buttonStyle(PressStyle()).allowsHitTesting(stores != nil).accessibilityLabel("Set \(index + 1), \(name(set))")
            OptionsMenu("Options for set \(index + 1)") { options(index, set) }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.height) < 32, stores != nil else { return }
            if value.translation.width > 75 { copy(above: index) }
            if value.translation.width < -75 { deletion = set }
        })
        .accessibilityAction(named: "Copy set above") { copy(above: index) }
    }

    @ViewBuilder private func options(_ index: Int, _ set: LoggedSet) -> some View {
        if stores != nil {
            Button("Edit set", systemImage: "pencil") { editing = set }
            Menu("Kind of set", systemImage: "tag") { ForEach(SetKind.allCases, id: \.self) { kind in Button(kind.rawValue.athleteTitle) { mark(set, kind) } } }
        }
        Button("Copy set above", systemImage: "plus.square.on.square") { copy(above: index) }
        Button("Remove set", systemImage: "trash", role: .destructive) { if stores != nil { deletion = set } else { remove(set) } }
    }

    private func name(_ set: LoggedSet) -> String {
        [set.weightLb.map { prefs.displayWeight($0) } ?? (set.reps == nil ? nil : "Bodyweight"), set.reps.map { "\($0)" }].compactMap(\.self).joined(separator: " × ")
    }

    private func note(_ set: LoggedSet) -> String? {
        let parts = [set.isWarmup ? "Warm-up" : nil, set.isEachHand ? "each hand" : nil, details[set.id]?.summary].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ").capitalizedFirst
    }

    private func mark(_ set: LoggedSet, _ kind: SetKind) {
        guard let index = loggedEx.sets.firstIndex(where: { $0.id == set.id }) else { return }
        loggedEx.sets[index].isWarmup = kind == .warmup
        details[set.id, default: SetDetails()].kind = kind
        if kind == .timed { editing = loggedEx.sets[index] } else { details[set.id]?.seconds = nil }
        logger.saveSnapshot()
        HapticPlayer.shared.play(.tick)
    }

    private func remove(_ set: LoggedSet) {
        details.removeValue(forKey: set.id)
        logger.removeSet(from: loggedEx.id, setId: set.id)
    }

    private func copy(above index: Int) {
        let sets = logged
        guard !sets.isEmpty else { return }
        let old = sets[min(max(index - 1, 0), sets.count - 1)]
        let copy = LoggedSet(id: UUID(), weightText: old.weightText, repsText: old.repsText, isWarmup: old.isWarmup, isEachHand: old.isEachHand)
        loggedEx.sets.append(copy)
        details[copy.id] = details[old.id]
        logger.saveSnapshot()
        HapticPlayer.shared.play(.confirm)
    }

    // MARK: - Last time

    private var before: some View {
        AtlasSection("Last time") {
            if let sessions = logger.history[exercise.id] {
                if let latest = sessions.first {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(latest.sets) { set in
                            Text((set.pounds.map { prefs.displayWeight($0) } ?? "Bodyweight") + (set.is_each_hand == true ? " each hand" : "") + (set.reps.map { " × \($0)" } ?? "")).font(.body.monospacedDigit())
                        }
                    }
                } else {
                    Text("This is your first session with this exercise.").foregroundStyle(AtlasDesign.Ink.secondary)
                }
            } else if let failure = logger.lastSessionCache[exercise.id] {
                LoadRetry(failure) { await logger.prefetchExerciseHistory(userId: userId, exerciseIds: [exercise.id]) }
            } else {
                Text("Loading your last sets").foregroundStyle(AtlasDesign.Ink.secondary)
            }
        } more: { if let last { Text(Words.day(last.startedAt)) } }
    }

    // MARK: - More

    private var more: some View {
        VStack(spacing: 0) {
            Button(action: onAddNote) { AtlasRow("Note", detail: savedNote ?? "Seat height, grip, anything to remember", opens: true) }
            Button(action: onShowExercises) { AtlasRow("Exercises in this workout", detail: logger.exercises.map(\.exercise.name).joined(separator: ", "), opens: true) }
            Button {
                let words = "how to \(exercise.name) proper form".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                if let url = URL(string: "https://www.youtube.com/results?search_query=\(words)") { openURL(url) }
            } label: { AtlasRow("How to do it", detail: "Videos on YouTube", opens: true) }
        }
        .buttonStyle(PressStyle())
    }

    private var compare: some View {
        AtlasSection("Compared with before") {
            VStack(alignment: .leading, spacing: 8) {
                if let insight {
                    Text(insight).fixedSize(horizontal: false, vertical: true)
                    if let insightDate { Text("Written \(insightDate.formatted(.relative(presentation: .named)))").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
                }
                if let insightError { Text(insightError).foregroundStyle(AtlasDesign.Ink.secondary) }
                Button(isComparing ? "Comparing your sets" : insight == nil ? "Compare my sets" : "Compare again") { Task { await writeInsight() } }.buttonStyle(ChipStyle()).disabled(isComparing)
            }
        }
    }

    private func writeInsight() async {
        isComparing = true
        defer { isComparing = false }
        var sessions: [(date: Date, sets: [(weightLb: Double, reps: Int)])] = []
        for session in logger.history[exercise.id] ?? [] {
            let sets = session.sets.compactMap { row in row.reps.map { (weightLb: row.pounds ?? 0, reps: $0) } }
            if !sets.isEmpty { sessions.append((session.startedAt, sets)) }
        }
        guard sessions.count >= 3 else {
            insightError = "Log three sessions with this exercise to compare your sets."
            return
        }
        insightError = nil
        let text = await AIService.shared.exerciseAnalysis(userId: userId, exerciseId: exercise.id, exerciseName: exercise.name, sessions: sessions, lastSetDate: sessions.first?.date)
        if let text { (insight, insightDate) = (AIService.stripMarkdown(text), Date()) } else { insightError = "Couldn’t load the comparison. Try again." }
    }
}

extension DotPicture {
    /// The sets of one exercise: a row for each set, a dot for each rep. The small dots are last time.
    static func reps(_ sets: [(reps: Int, isWarmup: Bool)], last: [Int], palette: DotPalette) -> DotPicture {
        let rows = min(max(sets.count + 1, last.count, 3), 8)
        let first = max(sets.count - rows, 0)
        let columns = min(max(10, sets.map(\.reps).max() ?? 0, last.max() ?? 0), 20)
        return grid(columns: columns, rows: rows, palette: palette) { x, y in
            let index = y + first
            let set = sets.indices.contains(index) ? sets[index] : nil
            let usual = last.indices.contains(index) ? last[index] : 0
            return Cell(.training, lit: x < max(set?.reps ?? 0, set == nil ? 0 : 1) ? 1 : 0, hint: x < usual ? 1 : 0, part: index + 1, shade: set?.isWarmup == true ? 0.78 : nil)
        }
    }
}
