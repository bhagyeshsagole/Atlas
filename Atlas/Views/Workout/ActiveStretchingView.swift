import SwiftUI

enum StretchSide: String, CaseIterable, Identifiable {
    case both = "Both", left = "Left", right = "Right"
    var id: String { rawValue }
}

/// A running stretch session. The field of dots empties while a hold runs, so it reads from the floor.
struct ActiveStretchingView: View {
    @Bindable var logger: WorkoutLoggerService
    let userId: UUID
    let onFinish: () -> Void

    @Environment(WorkoutSessionManager.self) private var sessionManager
    @State private var currentIndex = 0
    @State private var finishFailed = false
    @State private var shouldCelebrate = false
    @State private var sides: [UUID: StretchSide] = [:]
    @State private var showExerciseList = false
    @State private var showDiscardAlert = false
    @State private var isSaving = false
    @State private var didSave = false
    @State private var showSummary = false

    var body: some View {
        NavigationStack {
            TabView(selection: $currentIndex) {
                if logger.exercises.isEmpty {
                    AtlasPage(isClear: true) { EmptyPicture(picture: .drain(1, palette: Look.shared.palette), sentence: "Add the first stretch to start a timer.", action: "Add a stretch") { showExerciseList = true } }.tag(0)
                }
                ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { index, exercise in
                    TimelineView(.periodic(from: .now, by: 1)) { tick in
                        StretchPage(loggedEx: exercise, logger: logger, now: tick.date, sides: $sides, onAddSet: { addSet(to: exercise) }, onRemoveSet: { removeLastSet(for: exercise) })
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .atlasRoom()
            .disabled(isSaving)
            .navigationTitle(logger.sessionName).pageSubtitle(logger.exercises.count > 1 ? "\(min(currentIndex + 1, logger.exercises.count)) of \(logger.exercises.count)" : "").navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .onChange(of: currentIndex) { _, new in
                logger.currentExerciseIndex = new
                logger.saveSnapshot()
            }
            .sheet(isPresented: $showExerciseList) { StretchList(logger: logger, currentIndex: $currentIndex, userId: userId).presentationDetents([.medium, .large]) }
            .fullScreenCover(isPresented: $showSummary) {
                WorkoutSummaryView(logger: logger, userId: userId, shouldCelebrate: shouldCelebrate) {
                    showSummary = false
                    onFinish()
                }
                .presentationBackground { AtlasRoom() }
            }
            .alert("Couldn’t save your stretches", isPresented: $finishFailed) {
                Button("Try again") { Task { await finishSession() } }
                Button("Keep stretching", role: .cancel) {}
            } message: { Text("Your session is still open.") }
            .alert("Discard this session?", isPresented: $showDiscardAlert) {
                Button("Discard", role: .destructive, action: onFinish)
                Button("Keep stretching", role: .cancel) {}
            } message: { Text("The holds you did will be deleted.") }
        }
        .tint(AtlasDesign.Ink.primary)
        .templateExerciseUpdatePrompt(logger: logger, userId: userId)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Menu {
                Button("Keep it running", systemImage: "rectangle.portrait.and.arrow.forward") { sessionManager.minimise() }
                Button("Discard session", systemImage: "trash", role: .destructive) { showDiscardAlert = true }
            } label: { Image(systemName: "xmark") }
            .accessibilityLabel("Leave the session").accessibilityHint("Keeps it running or discards it")
        }
        ToolbarItem(placement: .topBarTrailing) { Button("Stretches in this session", systemImage: "list.bullet") { showExerciseList = true } }
        ToolbarItem(placement: .confirmationAction) { Button(isSaving ? "Saving" : "Finish") { Task { await finishSession() } }.disabled(isSaving || logger.isSaving || didSave) }
    }

    private func addSet(to exercise: LoggedExercise) {
        logger.addSet(to: exercise.id)
        Haptics.light()
    }

    private func removeLastSet(for exercise: LoggedExercise) {
        guard let last = exercise.sets.last else { return }
        sides.removeValue(forKey: last.id)
        logger.removeSet(from: exercise.id, setId: last.id)
    }

    private func finishSession() async {
        guard !isSaving, !logger.isSaving, !didSave else { return }
        isSaving = true
        defer { isSaving = false }
        shouldCelebrate = logger.finished == nil
        do {
            _ = try await logger.finish(for: userId)
            Task { await AthleteSession.shared.stores?.history.load(force: true) }
            didSave = true
            showSummary = true
        } catch {
            logger.saveSnapshot()
            finishFailed = true
        }
    }
}

private struct StretchList: View {
    let logger: WorkoutLoggerService
    @Binding var currentIndex: Int
    let userId: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false

    var body: some View {
        NavigationStack {
            AtlasPage {
                VStack(spacing: 0) {
                    ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { index, exercise in
                        Button {
                            currentIndex = index
                            dismiss()
                        } label: { AtlasRow(exercise.exercise.name, detail: exercise.exercise.muscleGroupDisplay, value: exercise.sets.count == 1 ? "1 hold" : "\(exercise.sets.count) holds") }
                            .buttonStyle(PressStyle()).accessibilityAddTraits(index == currentIndex ? .isSelected : [])
                    }
                }
            }
            .navigationTitle("Stretches").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Add a stretch", systemImage: "plus") { isAdding = true } }
            }
            .sheet(isPresented: $isAdding) { ExercisePicker(userId: userId) { exercise in Task { await logger.addExercise(exercise, userId: userId) } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }
}

private struct StretchPage: View {
    let loggedEx: LoggedExercise
    let logger: WorkoutLoggerService
    let now: Date
    @Binding var sides: [UUID: StretchSide]
    let onAddSet: () -> Void
    let onRemoveSet: () -> Void
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .largeTitle) private var large = 92.0

    private var holds: [HoldTimer] { loggedEx.sets.map { logger.hold(for: $0) } }
    /// The first hold that isn't done, or the last one.
    private var index: Int { holds.firstIndex { !$0.isDone(at: now) } ?? max(0, holds.count - 1) }
    private var set: LoggedSet? { loggedEx.sets.indices.contains(index) ? loggedEx.sets[index] : nil }
    private var hold: HoldTimer { holds.indices.contains(index) ? holds[index] : HoldTimer() }

    var body: some View {
        AtlasPage(spacing: 24, isClear: true) {
            VStack(alignment: .leading, spacing: 2) {
                Text(loggedEx.exercise.name).font(AtlasDesign.TypeStyle.masthead).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                Text(loggedEx.exercise.muscleGroupDisplay).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            if holds.isEmpty {
                EmptyPicture(picture: .drain(1, palette: Look.shared.palette), sentence: "Add a hold to start the timer.", action: "Add a hold", run: onAddSet)
            } else {
                timer
            }
            VStack(spacing: 0) {
                if !holds.isEmpty {
                    Button(action: onAddSet) { AtlasRow("Add a hold", value: holds.count == 1 ? "1 so far" : "\(holds.count) so far") }
                    Button(action: onRemoveSet) { AtlasRow("Remove the last hold") }
                }
                Button {
                    let name = loggedEx.exercise.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let url = URL(string: "https://www.youtube.com/results?search_query=\(name)+stretching+form") { openURL(url) }
                } label: { AtlasRow("How to do it", detail: "Videos on YouTube", opens: true) }
            }
            .buttonStyle(PressStyle())
        }
        .safeAreaInset(edge: .bottom) { if !holds.isEmpty { controls } }
    }

    private var timer: some View {
        let seconds = hold.remaining(at: now), isDone = hold.isDone(at: now)
        return VStack(alignment: .leading, spacing: 16) {
            DotView(picture: .drain(isDone ? 1 : 1 - hold.progress(at: now), palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 220).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("\(seconds / 60):\(String(format: "%02d", seconds % 60))").font(.system(size: large, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText(countsDown: true)).accessibilityLabel(isDone ? "Hold done" : "\(seconds) seconds left")
                Text(isDone ? "All \(holds.count) \(holds.count == 1 ? "hold" : "holds") done." : "Hold \(index + 1) of \(holds.count)").font(.title3)
            }
            HStack(spacing: 8) {
                ForEach(StretchSide.allCases) { side in
                    Button(side.rawValue) { if let set { sides[set.id] = side } }.buttonStyle(ChipStyle(isOn: (set.flatMap { sides[$0.id] } ?? .both) == side))
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Side")
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: holds.filter { $0.isDone(at: now) }.count) { old, new in new > old }
    }

    private var controls: some View {
        AtlasPanel(floats: true) {
            HStack(spacing: 12) {
                adjust("−10 s", "10 seconds less", -10)
                RoundAction(role: .training, label: hold.isDone(at: now) ? "Do this hold again" : hold.isRunning(at: now) ? "Pause" : "Start the hold",
                            symbol: hold.isDone(at: now) ? "arrow.counterclockwise" : hold.isRunning(at: now) ? "pause.fill" : "play.fill", size: 76, action: toggle)
                adjust("+10 s", "10 seconds more", 10)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 8)
    }

    private func adjust(_ title: String, _ label: String, _ by: Int) -> some View {
        Button(title) {
            guard let set else { return }
            logger.adjustHold(for: set, by: by)
            Haptics.light()
        }
        .buttonStyle(AtlasActionStyle(emphasis: .secondary)).accessibilityLabel(label)
    }

    private func toggle() {
        guard let set else { return }
        let instant = Date.now
        for exercise in logger.exercises {
            for other in exercise.sets where other.id != set.id && logger.hold(for: other).isRunning(at: instant) { logger.toggleHold(for: other, now: instant) }
        }
        logger.toggleHold(for: set, now: instant)
        Haptics.medium()
    }
}

extension DotPicture {
    /// The time that is left as a field that empties from the top.
    static func drain(_ share: Double, role: DotRole = .training, columns: Int = 15, rows: Int = 8, palette: DotPalette) -> DotPicture {
        let total = columns * rows, left = Int((min(max(share, 0), 1) * Double(total)).rounded(.up))
        return grid(columns: columns, rows: rows, palette: palette) { x, y in Cell(role, lit: (rows - 1 - y) * columns + x < left ? 1 : 0) }
    }
}
