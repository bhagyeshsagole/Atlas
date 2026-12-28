import SwiftUI

/// Two ways into a stretch session: pick the stretches, or describe a routine.
struct StretchQuickStartSheet: View {
    let userId: UUID
    let onReady: (WorkoutLoggerService) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var showAIPath = false
    @State private var aiPrompt = ""
    @State private var isGenerating = false
    @State private var generatedExercises: [ParsedExercise] = []
    @State private var aiError: String?
    @State private var isStarting = false
    @State private var startFailed = false
    @State private var showExercisePicker = false
    @State private var selectedExercises: [Exercise] = []

    var body: some View {
        NavigationStack {
            AtlasPage {
                if !showAIPath && selectedExercises.isEmpty {
                    VStack(spacing: 0) {
                        Button { showExercisePicker = true } label: { AtlasRow("Pick stretches", detail: "From the library or your own", opens: true) { PartBadge(role: .training, symbol: "list.bullet", size: 40) } }
                        Button { withAnimation(.smooth(duration: 0.2)) { showAIPath = true } } label: { AtlasRow("Describe a routine", detail: "AI suggests stretches and hold times", opens: true) { PartBadge(role: .training, symbol: "text.alignleft", size: 40) } }
                    }
                    .buttonStyle(PressStyle())
                } else if showAIPath {
                    describe
                    if !generatedExercises.isEmpty { suggested }
                } else {
                    picked
                }
            }
            .navigationTitle("Stretching").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(showAIPath || !selectedExercises.isEmpty ? "Back" : "Cancel") {
                        if showAIPath {
                            withAnimation { showAIPath = false; generatedExercises = []; aiError = nil }
                        } else if !selectedExercises.isEmpty {
                            selectedExercises = []
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .interactiveDismissDisabled(isStarting)
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(userId: userId) { exercise in
                    if !selectedExercises.contains(where: { $0.id == exercise.id }) { withAnimation { selectedExercises.append(exercise) } }
                }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    private var describe: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Such as hips and back, 45 seconds each side", text: $aiPrompt, axis: .vertical).font(.title3).lineLimit(2...6)
                if let aiError { Text(aiError).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
                HStack {
                    Spacer()
                    Button(isGenerating ? "Thinking" : generatedExercises.isEmpty ? "Suggest stretches" : "Suggest again") { Task { await generateExercises() } }
                        .buttonStyle(ChipStyle(isOn: true)).disabled(aiPrompt.trimmed.isEmpty || isGenerating)
                }
            }
        }
    }

    private var suggested: some View {
        VStack(alignment: .leading, spacing: 16) {
            AtlasSection("Stretches") {
                VStack(spacing: 0) {
                    ForEach(generatedExercises) { exercise in
                        line(exercise.name, exercise.muscleGroup.athleteTitle, holds(exercise)) { generatedExercises.removeAll { $0.id == exercise.id } }
                    }
                }
            }
            if startFailed { Text("Couldn’t add all the stretches. Your list is unchanged. Check your connection and try again.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
            Button(isStarting ? "Starting" : "Start session") { Task { await startAISession() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isStarting)).disabled(isStarting)
        }
    }

    private var picked: some View {
        VStack(alignment: .leading, spacing: 16) {
            AtlasSection("Stretches") {
                VStack(spacing: 0) { ForEach(selectedExercises) { exercise in line(exercise.name, exercise.muscle_group.athleteTitle, nil) { selectedExercises.removeAll { $0.id == exercise.id } } } }
            } more: { Button("Add") { showExercisePicker = true } }
            Button("Start session") { Task { await startManualSession() } }.buttonStyle(AtlasActionStyle(emphasis: .primary))
        }
    }

    private func line(_ name: String, _ detail: String, _ value: String?, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            AtlasRow(name, detail: detail, value: value)
            Button("Remove \(name)", systemImage: "xmark") { withAnimation(.smooth(duration: 0.2)) { remove() } }.labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary).buttonStyle(PressStyle())
        }
    }

    private func holds(_ exercise: ParsedExercise) -> String {
        let count = exercise.sets.count, seconds = exercise.sets.first?.holdDurationSeconds ?? 30
        return "\(count) × " + (seconds >= 60 ? Units.clock(Double(seconds)) + " min" : "\(seconds) s")
    }

    // MARK: - Actions

    private func generateExercises() async {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let prompt = aiPrompt.trimmed
        guard !prompt.isEmpty else { return }
        aiError = nil
        isGenerating = true
        defer { isGenerating = false }
        guard let parsed = await WorkoutParserService.shared.parseStretchTemplatePrompt(prompt), !parsed.exercises.isEmpty else {
            aiError = "No stretches came back. Name a few of them or how long to hold."
            return
        }
        withAnimation(.smooth(duration: 0.25)) { generatedExercises = parsed.exercises }
    }

    private func startAISession() async {
        guard !isStarting, !generatedExercises.isEmpty else { return }
        isStarting = true
        defer { isStarting = false }
        let logger = WorkoutLoggerService(name: "Stretching", workoutType: "stretch")
        startFailed = false
        do {
            try await logger.add(generatedExercises, for: userId)
        } catch {
            startFailed = true
            return
        }
        onReady(logger)
    }

    private func startManualSession() async {
        let logger = WorkoutLoggerService(name: "Stretching", workoutType: "stretch")
        for exercise in selectedExercises { await logger.addExercise(exercise, userId: userId) }
        onReady(logger)
    }
}
