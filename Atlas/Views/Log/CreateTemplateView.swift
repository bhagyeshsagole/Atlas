import OSLog
import SwiftUI

/// A new template: its name, its kind, and either a description for AI or your own choice of exercises.
struct CreateTemplateView: View {

    let userId: UUID
    /// Called with the newly created template (for the caller to navigate into it).
    let onCreated: (WorkoutTemplate) -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var nameFocused: Bool

    // ── Step 1 state ────────────────────────────────────────────────
    @State private var name: String = ""
    @State private var selectedType: WorkoutTypeOption = .lift

    // ── AI path state ────────────────────────────────────────────────
    @State private var showAIPath = false
    @State private var aiPrompt: String = ""
    @State private var isGenerating = false
    @State private var generatedExercises: [ParsedExercise] = []
    @State private var aiErrorMessage: String? = nil
    @State private var isSaving = false
    @State private var showAIExercisePicker = false

    // ── Manual path state ────────────────────────────────────────────
    @State private var isCreatingManual = false

    @State private var draft = TemplateDraft()
    @State private var manualFailed = false
    @State private var restored = false

    enum WorkoutTypeOption: String, CaseIterable, Identifiable {
        case lift    = "Weight training"
        case stretch = "Stretching"
        var id: String { rawValue }
        var apiValue: String {
            switch self {
            case .lift:    return "lift"
            case .stretch: return "stretch"
            }
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }
    private var nameIsValid: Bool { !trimmedName.isEmpty }
    private var canGenerate: Bool {
        nameIsValid && !aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            AtlasPage {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Name, such as Push day", text: $name).font(AtlasDesign.TypeStyle.masthead).submitLabel(.done).textInputAutocapitalization(.words).focused($nameFocused).frame(minHeight: 44)
                    Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
                    HStack(spacing: 8) { ForEach(WorkoutTypeOption.allCases) { option in Button(option.rawValue) { withAnimation(.smooth(duration: 0.2)) { selectedType = option } }.buttonStyle(ChipStyle(isOn: selectedType == option)) } }
                }
                if showAIPath {
                    describe
                    if !generatedExercises.isEmpty { suggested }
                } else {
                    ways
                }
            }
            .navigationTitle("New template").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if showAIPath {
                        Button("Back") { withAnimation(.smooth(duration: 0.2)) { showAIPath = false; generatedExercises = []; aiErrorMessage = nil } }
                    } else {
                        Button("Cancel") { clearDraft(); dismiss() }
                    }
                }
            }
            .sheet(isPresented: $showAIExercisePicker) {
                ExercisePicker(userId: userId) { exercise in
                    let alreadyIn = generatedExercises.contains { $0.name.lowercased() == exercise.name.lowercased() }
                    if !alreadyIn {
                        let sets = (1...3).map { ParsedSet(setNumber: $0, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false) }
                        withAnimation { generatedExercises.append(ParsedExercise(name: exercise.name, muscleGroup: exercise.muscle_group, sets: sets)) }
                    }
                }
            }
            .disabled(isSaving || isCreatingManual)
            .interactiveDismissDisabled(isSaving || isCreatingManual)
            .onAppear { restoreDraft() }
            .onChange(of: name)               { saveDraft() }
            .onChange(of: selectedType)       { saveDraft() }
            .onChange(of: showAIPath)         { saveDraft() }
            .onChange(of: aiPrompt)           { saveDraft() }
            .onChange(of: generatedExercises) { saveDraft() }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
    }

    // MARK: - Two ways

    private var ways: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                AppLogger.data.debug("[CreateTemplate] Path: Manual")
                Task { await createManualTemplate() }
            } label: { AtlasRow(isCreatingManual ? "Creating the template" : "Pick exercises", detail: "From the library or your own", opens: true) { PartBadge(role: .training, symbol: "list.bullet", size: 40) } }
            Button {
                AppLogger.data.debug("[CreateTemplate] Path: AI")
                withAnimation(.smooth(duration: 0.2)) { showAIPath = true }
            } label: { AtlasRow("Describe it", detail: "AI suggests exercises, and you change what you like", opens: true) { PartBadge(role: .training, symbol: "text.alignleft", size: 40) } }
            if !nameIsValid { Text("Give it a name first.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).padding(.top, 12) }
            if manualFailed { Text("Couldn’t create the template. Check your connection and try again.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning).padding(.top, 12) }
        }
        .buttonStyle(PressStyle()).disabled(!nameIsValid || isCreatingManual)
    }

    private var describe: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: 16) {
                TextField(selectedType == .stretch ? "Such as hips and back, 45 seconds each side" : "Such as heavy chest and triceps, with bench press", text: $aiPrompt, axis: .vertical).font(.title3).lineLimit(2...8)
                Text("Exercises you name are always included.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                if let aiErrorMessage { Text(aiErrorMessage).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
                HStack {
                    Spacer()
                    Button(isGenerating ? "Thinking" : generatedExercises.isEmpty ? "Suggest exercises" : "Suggest again") { Task { await generateExercises() } }.buttonStyle(ChipStyle(isOn: true)).disabled(!canGenerate)
                }
            }
        }
    }

    private var suggested: some View {
        VStack(alignment: .leading, spacing: 16) {
            AtlasSection("Exercises") {
                VStack(spacing: 0) {
                    ForEach($generatedExercises) { $exercise in
                        ParsedExerciseRow(exercise: $exercise, isStretch: selectedType == .stretch) { generatedExercises.removeAll { $0.id == exercise.id } }
                    }
                }
            } more: { Button("Add") { showAIExercisePicker = true } }
            Button(isSaving ? "Saving" : "Save template") { Task { await saveAITemplate() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving)).disabled(isSaving || !nameIsValid)
        }
    }

    // MARK: - Actions

    private func dismissKeyboard() {
        nameFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func generateExercises() async {
        dismissKeyboard()
        let prompt = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        aiErrorMessage = nil
        isGenerating = true
        defer { isGenerating = false }

        let parsed: ParsedWorkout?
        if selectedType == .stretch {
            parsed = await WorkoutParserService.shared.parseStretchTemplatePrompt(prompt)
        } else {
            parsed = await WorkoutParserService.shared.parseLiftTemplatePrompt(prompt)
        }

        guard let parsed, !parsed.exercises.isEmpty else {
            aiErrorMessage = "No exercises came back. Add a little more detail and try again."
            return
        }

        withAnimation(.easeOut(duration: 0.3)) {
            generatedExercises = parsed.exercises
            if trimmedName.isEmpty && !parsed.title.isEmpty {
                name = parsed.title
            }
        }
    }

    private func saveAITemplate() async {
        dismissKeyboard()
        guard !generatedExercises.isEmpty else { return }
        isSaving = true

        let parsed = ParsedWorkout(
            title: trimmedName.isEmpty ? "New template" : trimmedName,
            workoutType: selectedType.apiValue,
            workoutSubtype: nil,
            exercises: generatedExercises
        )

        saveDraft()
        do {
            let template = try await ExerciseService.shared.saveTemplate(parsed, id: draft.id, userId: userId)
            clearDraft()
            isSaving = false
            onCreated(template)
            dismiss()
            // Reload list in background — don't block dismissal
            Task { await ExerciseService.shared.loadTemplates(userId: userId) }
        } catch {
            isSaving = false
            aiErrorMessage = "Couldn’t save the template. Try again."
        }
    }

    private func createManualTemplate() async {
        dismissKeyboard()
        guard !isCreatingManual else { return }
        manualFailed = false
        isCreatingManual = true
        defer { isCreatingManual = false }

        if let template = await ExerciseService.shared.createTemplate(
            name: trimmedName,
            workoutType: selectedType.apiValue,
            workoutSubtype: nil,
            userId: userId
        ) {
            await ExerciseService.shared.loadTemplates(userId: userId)
            clearDraft()
            onCreated(template)
            dismiss()
        } else { manualFailed = true }
    }

    // MARK: - Draft Persistence

    private func saveDraft() {
        guard restored else { return }
        draft.name = name
        draft.type = selectedType.apiValue
        draft.usesAI = showAIPath
        draft.prompt = aiPrompt
        draft.exercises = generatedExercises
        draft.save(for: userId)
    }

    private func restoreDraft() {
        guard !restored else { return }
        restored = true
        guard let saved = TemplateDraft.load(for: userId) else { return }
        draft = saved
        name = saved.name
        selectedType = saved.type == "stretch" ? .stretch : .lift
        showAIPath = saved.usesAI
        aiPrompt = saved.prompt
        generatedExercises = saved.exercises
    }

    private func clearDraft() {
        restored = false
        TemplateDraft.remove(for: userId)
    }

}
