import AppIntents
import SwiftUI

/// A running workout. Every exercise is a page, and the way to log a set stays under the thumb.
struct ActiveWorkoutView: View {
    @Bindable var logger: WorkoutLoggerService
    let userId: UUID
    let onFinished: () -> Void

    @Environment(WorkoutSessionManager.self) private var sessionManager
    @SceneStorage("atlas.lift.activeFields") private var setFields: Data?
    @State private var currentIndex = 0
    @State private var sheet: Page?
    @State private var showSummary = false
    @State private var finishing = false
    @State private var finishFailed = false
    @State private var shouldCelebrate = false
    @State private var showDiscardAlert = false

    private enum Page: Int, Identifiable {
        case picker, list, set, note, time
        var id: Self { self }
    }

    private var details: Binding<[UUID: SetDetails]> {
        Binding(get: {
            guard let setFields, let values = try? JSONDecoder().decode([UUID: SetDetails].self, from: setFields) else { return [:] }
            let ids = Set(logger.exercises.flatMap(\.sets).map(\.id))
            return values.filter { ids.contains($0.key) }
        }, set: { setFields = try? JSONEncoder().encode($0) })
    }

    private var currentExercise: LoggedExercise? { logger.exercises.indices.contains(currentIndex) ? logger.exercises[currentIndex] : nil }
    private var stores: AthleteStores? { AthleteSession.shared.stores.flatMap { $0.account == userId ? $0 : nil } }

    var body: some View {
        NavigationStack {
            Group {
                if logger.exercises.isEmpty {
                    AtlasPage {
                        EmptyPicture(picture: .lift([], palette: Look.shared.palette), sentence: "Add the first exercise, then log your sets as you go.", action: "Add an exercise") { sheet = .picker }
                    }
                } else {
                    TabView(selection: $currentIndex) {
                        ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { index, exercise in
                            ExercisePage(loggedEx: exercise, userId: userId, logger: logger, details: details,
                                         onAddNote: { sheet = .note }, onShowExercises: { sheet = .list })
                                .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .onChange(of: currentIndex) { _, new in
                        logger.currentExerciseIndex = new
                        logger.saveSnapshot()
                    }
                    .safeAreaInset(edge: .bottom) { controls }
                }
            }
            .atlasRoom()
            .disabled(finishing)
            .interactiveDismissDisabled(true)
            .task(id: logger.exercises.map(\.exercise.id)) {
                let needed = logger.exercises.map(\.exercise.id).filter { !logger.loadedHistoryExerciseIds.contains($0) }
                if !needed.isEmpty { await logger.prefetchExerciseHistory(userId: userId, exerciseIds: needed) }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .sheet(item: $sheet, content: page)
            .fullScreenCover(isPresented: $showSummary) {
                WorkoutSummaryView(logger: logger, userId: userId, shouldCelebrate: shouldCelebrate) {
                    showSummary = false
                    onFinished()
                }
                .presentationBackground { AtlasRoom() }
            }
            .alert("Couldn’t save your workout", isPresented: $finishFailed) {
                Button("Try again") { Task { await finish() } }
                Button("Keep training", role: .cancel) {}
            } message: { Text("Your session is still open.") }
            .alert("Discard this workout?", isPresented: $showDiscardAlert) {
                Button("Discard", role: .destructive) {
                    setFields = nil
                    onFinished()
                }
                Button("Keep training", role: .cancel) {}
            } message: { Text("The sets you logged will be deleted.") }
        }
        .tint(AtlasDesign.Ink.primary)
        .templateExerciseUpdatePrompt(logger: logger, userId: userId)
        .userActivity("com.bhagyesh.Atlas.activeWorkout", isActive: true) { activity in
            activity.appEntityIdentifier = EntityIdentifier(for: WorkoutEntity.self, identifier: logger.entityIdentifier)
        }
    }

    // MARK: - Bars

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Menu {
                Button("Keep it running", systemImage: "rectangle.portrait.and.arrow.forward") { sessionManager.minimise() }
                if logger.workoutType == "lift", stores != nil { Button("Less time today", systemImage: "timer") { sheet = .time } }
                Button("Discard workout", systemImage: "trash", role: .destructive) { showDiscardAlert = true }
            } label: { Image(systemName: "xmark") }
            .accessibilityLabel("Leave the workout").accessibilityHint("Keeps it running or discards it")
        }
        ToolbarItem(placement: .principal) { SessionClock(logger: logger, position: logger.exercises.count > 1 ? "\(currentIndex + 1) of \(logger.exercises.count)" : nil) }
        ToolbarItem(placement: .confirmationAction) {
            Button(finishing ? "Saving" : "Finish") {
                Haptics.medium()
                Task { await finish() }
            }
            .accessibilityHint("Saves the workout and shows its summary")
        }
    }

    private var controls: some View {
        AtlasPanel(floats: true) {
            VStack(spacing: 12) {
                SessionRestControls(logger: logger)
                HStack(spacing: 12) {
                    step(-1, "chevron.backward", "Previous exercise")
                    Button("Log a set") { sheet = .set }.buttonStyle(AtlasActionStyle(emphasis: .primary))
                    step(1, "chevron.forward", "Next exercise")
                }
            }
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder private func step(_ by: Int, _ symbol: String, _ label: String) -> some View {
        if logger.exercises.count > 1 {
            Button(label, systemImage: symbol) { withAnimation(.smooth(duration: 0.25)) { currentIndex += by } }
                .labelStyle(TapIcon(side: 54)).font(.body.weight(.semibold)).background(AtlasDesign.Ink.recessed, in: Circle())
                .buttonStyle(PressStyle()).disabled(!logger.exercises.indices.contains(currentIndex + by))
        }
    }

    // MARK: - Sheets

    @ViewBuilder private func page(_ page: Page) -> some View {
        switch page {
        case .picker:
            ExercisePicker(userId: userId, alreadyAddedIds: Set(logger.exercises.map(\.exercise.id)), onSelect: add).presentationBackground { AtlasRoom(isCalm: true) }
        case .list:
            ExerciseListSheet(logger: logger, currentIndex: $currentIndex, userId: userId).presentationDetents([.medium, .large])
        case .set:
            if let exercise = currentExercise { AddSetSheet(loggedEx: exercise, userId: userId, logger: logger) }
        case .note:
            if let exercise = currentExercise { NoteInputSheet(loggedEx: exercise, userId: userId, logger: logger).presentationDetents([.medium, .large]) }
        case .time:
            if let stores { NavigationStack { RemainingPlan(stores: stores, logger: logger) } }
        }
    }

    private func add(_ exercise: Exercise) {
        Task {
            await logger.addExercise(exercise, userId: userId)
            currentIndex = logger.exercises.count - 1
        }
    }

    private func finish() async {
        guard !finishing, !showSummary else { return }
        finishing = true
        defer { finishing = false }
        shouldCelebrate = logger.finished == nil
        do {
            let finished = try await logger.finish(for: userId)
            if let stores {
                let fields = details.wrappedValue
                for exercise in logger.exercises {
                    for (index, set) in exercise.sets.enumerated() where set.hasData {
                        guard let value = fields[set.id] else { continue }
                        let row = value.row(for: set, workout: finished.id, exercise: exercise.exercise.id, number: index + 1)
                        stores.sync.save(row, in: Tables.setWrites, id: set.id)
                    }
                }
                setFields = nil
                Task {
                    await stores.sync.settle()
                    await stores.history.load(force: true)
                }
            }
            showSummary = true
        } catch {
            logger.saveSnapshot()
            finishFailed = true
        }
    }
}

/// How long the session runs, and where in it you are.
private struct SessionClock: View {
    let logger: WorkoutLoggerService
    let position: String?

    /// Sets added to an earlier workout have no running clock.
    private var runs: Bool { logger.attachToWorkoutId == nil && Calendar.current.isDateInToday(logger.startedAt) }

    var body: some View {
        VStack(spacing: 0) {
            if runs { Text(logger.startedAt, style: .timer).font(.headline.monospacedDigit()).accessibilityLabel(Text("Time in this workout: \(Text(logger.startedAt, style: .timer))")) } else { Text(logger.sessionName).font(.headline).lineLimit(1) }
            if let position { Text(position).font(.caption.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary).accessibilityLabel("Exercise \(position)") }
        }
        .multilineTextAlignment(.center)
    }
}

// MARK: - Exercises of the session

private struct ExerciseListSheet: View {
    @Bindable var logger: WorkoutLoggerService
    @Binding var currentIndex: Int
    let userId: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var exerciseToDelete: LoggedExercise?
    @State private var showTemplateRemoveAlert = false
    @State private var removing = false
    @State private var failedRemoval: LoggedExercise?
    @State private var showExercisePicker = false

    var body: some View {
        NavigationStack {
            AtlasList {
                if let failedRemoval {
                    LoadRetry("Couldn’t remove \(failedRemoval.exercise.name) from the template.") { await removeBoth(failedRemoval) }.listRowSeparator(.hidden)
                }
                ForEach(Array(logger.exercises.enumerated()), id: \.element.id) { index, exercise in
                    let count = exercise.sets.filter(\.hasData).count
                    Button {
                        currentIndex = min(index, logger.exercises.count - 1)
                        dismiss()
                    } label: {
                        AtlasRow(exercise.exercise.name, detail: exercise.exercise.muscleGroupDisplay, value: count == 1 ? "1 set" : "\(count) sets") {
                            PartBadge(role: .training, symbol: count > 0 ? "checkmark" : "dumbbell", isOn: count > 0, size: 36)
                        }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityAddTraits(index == currentIndex ? .isSelected : [])
                    .listRowInsets(.init(top: 0, leading: 20, bottom: 0, trailing: 20)).listRowSeparator(.hidden)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) { Button("Remove", systemImage: "trash", role: .destructive) { ask(exercise) } }
                    .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { ask(exercise) } }
                }
            }
            .navigationTitle("Exercises").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { Button("Add an exercise", systemImage: "plus") { showExercisePicker = true } }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(userId: userId, alreadyAddedIds: Set(logger.exercises.map(\.exercise.id))) { exercise in
                    Task {
                        await logger.addExercise(exercise, userId: userId)
                        currentIndex = logger.exercises.count - 1
                    }
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .disabled(removing)
            .alert("Remove it from the template too?", isPresented: $showTemplateRemoveAlert, presenting: exerciseToDelete) { exercise in
                Button("This session only", role: .cancel) { deleteFromSession(exercise) }
                Button("Session and template", role: .destructive) { Task { await removeBoth(exercise) } }
            } message: { exercise in Text("\(exercise.exercise.name) is part of the template you started from.") }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
        .templateExerciseUpdatePrompt(logger: logger, userId: userId)
    }

    private func ask(_ exercise: LoggedExercise) {
        guard logger.templateId != nil else { return deleteFromSession(exercise) }
        exerciseToDelete = exercise
        showTemplateRemoveAlert = true
    }

    private func deleteFromSession(_ exercise: LoggedExercise) {
        let wasCurrentOrLater = logger.exercises.firstIndex(where: { $0.id == exercise.id }).map { $0 <= currentIndex } ?? false
        logger.removeExercise(id: exercise.id)
        if wasCurrentOrLater && currentIndex > 0 { currentIndex -= 1 }
        currentIndex = min(currentIndex, max(0, logger.exercises.count - 1))
    }

    private func removeBoth(_ exercise: LoggedExercise) async {
        guard let templateId = logger.templateId, !removing else { return }
        removing = true
        defer { removing = false }
        do {
            try await ExerciseService.shared.remove(exercise: exercise.exercise.id, from: templateId)
            failedRemoval = nil
            deleteFromSession(exercise)
        } catch {
            failedRemoval = exercise
        }
    }
}

// MARK: - Note

/// A note that stays with the exercise. The page behind it shows the change at once.
private struct NoteInputSheet: View {
    let loggedEx: LoggedExercise
    let userId: UUID
    let logger: WorkoutLoggerService
    @Environment(\.dismiss) private var dismiss
    @State private var noteText = ""
    @State private var isSaving = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            AtlasPage {
                AtlasPanel { TextField("Such as seat on 4, elbows in", text: $noteText, axis: .vertical).font(.title3).lineLimit(3...8).focused($focused) }
            }
            .navigationTitle("Note").pageSubtitle(loggedEx.exercise.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(isSaving ? "Saving" : "Save") { Task { await save() } }.disabled(isSaving) }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
        .task {
            if let existing = await logger.fetchNote(for: loggedEx.exercise.id, userId: userId) { noteText = existing }
            focused = true
        }
    }

    private func save() async {
        isSaving = true
        await logger.saveNote(for: loggedEx.exercise.id, userId: userId, text: noteText)
        // The summary shows it without another request.
        loggedEx.note = noteText
        isSaving = false
        NotificationCenter.default.post(name: .exerciseNoteDidSave, object: nil, userInfo: ["exerciseId": loggedEx.exercise.id, "text": noteText])
        dismiss()
    }
}

extension Notification.Name {
    static let exerciseNoteDidSave = Notification.Name("exerciseNoteDidSave")
}
