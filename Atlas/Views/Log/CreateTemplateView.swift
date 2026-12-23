import OSLog
import SwiftUI

// MARK: - CreateTemplateView
// Two-path template creation: AI-generated or manually via ExercisePicker.
// Replaces the old "New Template" / CreateTemplateFromPickerSheet screens.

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
    @State private var setCountEditId: UUID? = nil

    // ── Manual path state ────────────────────────────────────────────
    @State private var isCreatingManual = false

    // ── Draft persistence keys (UserDefaults) ─────────────────────────
    private enum DraftKey {
        static let name      = "ctv_draft_name"
        static let type      = "ctv_draft_type"
        static let showAI    = "ctv_draft_show_ai"
        static let prompt    = "ctv_draft_prompt"
        static let exercises = "ctv_draft_exercises"
    }

    enum WorkoutTypeOption: String, CaseIterable, Identifiable {
        case lift    = "Lift"
        case stretch = "Stretch"
        var id: String { rawValue }
        var apiValue: String {
            switch self {
            case .lift:    return "lift"
            case .stretch: return "stretch"
            }
        }
        var icon: String {
            switch self {
            case .lift:    return "dumbbell.fill"
            case .stretch: return "figure.flexibility"
            }
        }
        var accent: Color {
            switch self {
            case .lift:    return Theme.accentLifting
            case .stretch: return Theme.accentStretching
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
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.sm)

                    // ── Name field ───────────────────────────────────────
                    nameSection

                    // ── Type pills ───────────────────────────────────────
                    typeSection

                    if !showAIPath {
                        // ── Two big path buttons ─────────────────────────
                        VStack(spacing: Theme.Spacing.sm) {
                            if !nameIsValid {
                                Text("Enter a template name above to continue")
                                    .font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary.opacity(0.6))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, Theme.Spacing.xs)
                            }
                            aiPathButton
                            manualPathButton
                        }
                    } else {
                        // ── AI generation flow ───────────────────────────
                        aiFlowSection
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("New Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if showAIPath {
                        Button("Back") {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                showAIPath = false
                                generatedExercises = []
                                aiErrorMessage = nil
                            }
                        }
                        .tint(Theme.accent)
                    } else {
                        Button("Cancel") { clearDraft(); dismiss() }
                            .tint(Theme.accent)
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
                .presentationBackground(Color.black)
            }
            .onAppear { restoreDraft() }
            .onChange(of: name)               { saveDraft() }
            .onChange(of: selectedType)       { saveDraft() }
            .onChange(of: showAIPath)         { saveDraft() }
            .onChange(of: aiPrompt)           { saveDraft() }
            .onChange(of: generatedExercises) { saveDraft() }
        }
    }

    // MARK: - Name Section

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("TEMPLATE NAME")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)

            TextField("e.g. Push Day", text: $name)
                .font(Theme.Font.title2)
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.accent)
                .submitLabel(.done)
                .autocorrectionDisabled(false)
                .textInputAutocapitalization(.words)
                .focused($nameFocused)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
    }

    // MARK: - Type Section

    private var typeSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text("WORKOUT TYPE")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, Theme.Spacing.xs)

            HStack(spacing: Theme.Spacing.xs) {
                ForEach(WorkoutTypeOption.allCases) { option in
                    let isSelected = selectedType == option
                    if isSelected {
                        Button {
                            withAnimation(.bouncy(duration: 0.25)) { selectedType = option }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: option.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(option.rawValue)
                                    .font(Theme.Font.callout)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(option.accent)
                    } else {
                        Button {
                            withAnimation(.bouncy(duration: 0.25)) { selectedType = option }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: option.icon)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(option.rawValue)
                                    .font(Theme.Font.callout)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.glass)
                        .tint(Theme.textSecondary)
                    }
                }
            }
        }
    }

    // MARK: - AI Path Button

    private var aiPathButton: some View {
        Button {
            guard nameIsValid else { return }
            AppLogger.data.debug("[CreateTemplate] Path: AI")
            withAnimation(.easeInOut(duration: 0.2)) { showAIPath = true }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.accent.opacity(0.18))
                        .frame(width: 52, height: 52)
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build with AI")
                        .font(Theme.Font.headline)
                        .foregroundStyle(nameIsValid ? Theme.textPrimary : Theme.textSecondary)
                    Text("Describe your workout, AI picks the exercises")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(nameIsValid ? Theme.accent : Theme.textSecondary.opacity(0.5))
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Theme.accent.opacity(nameIsValid ? 0.07 : 0.03))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .stroke(nameIsValid ? Theme.accent.opacity(0.3) : Color.clear, lineWidth: 1)
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .opacity(nameIsValid ? 1 : 0.45)
        .allowsHitTesting(nameIsValid)
    }

    // MARK: - Manual Path Button

    private var manualPathButton: some View {
        Button {
            guard nameIsValid else { return }
            AppLogger.data.debug("[CreateTemplate] Path: Manual")
            Task { await createManualTemplate() }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.textSecondary.opacity(0.12))
                        .frame(width: 52, height: 52)
                    if isCreatingManual {
                        ProgressView().tint(Theme.textSecondary)
                    } else {
                        Image(systemName: "list.bullet.rectangle.portrait")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Add Exercises Manually")
                        .font(Theme.Font.headline)
                        .foregroundStyle(nameIsValid ? Theme.textPrimary : Theme.textSecondary)
                    Text("Create template, then pick exercises from the library")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(nameIsValid ? Theme.textSecondary : Theme.textSecondary.opacity(0.3))
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .opacity(nameIsValid ? 1 : 0.45)
        .allowsHitTesting(nameIsValid && !isCreatingManual)
    }

    // MARK: - AI Flow Section

    @ViewBuilder
    private var aiFlowSection: some View {
        VStack(spacing: Theme.Spacing.md) {
            // Prompt input
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("DESCRIBE YOUR WORKOUT")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Spacing.xs)

                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    TextEditor(text: $aiPrompt)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 100)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                        .overlay(alignment: .topLeading) {
                            if aiPrompt.isEmpty {
                                let placeholder = selectedType == .stretch
                                    ? "e.g. Morning mobility — hip flexor 45s per side, cat-cow 2×30s, wall angles 2×45s"
                                    : "e.g. Heavy chest and tricep day with compounds and isolation"
                                Text(placeholder)
                                    .font(Theme.Font.callout)
                                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
                                    .padding(.horizontal, Theme.Spacing.sm)
                                    .padding(.top, 10)
                                    .allowsHitTesting(false)
                            }
                        }

                    Text("Be specific for best results. Mentioning exact exercises locks them in.")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)

                    if let err = aiErrorMessage {
                        Text(err)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.readinessRed)
                    }

                    if generatedExercises.isEmpty {
                        Button {
                            Task { await generateExercises() }
                        } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                if isGenerating {
                                    ProgressView().tint(Theme.textPrimary).scaleEffect(0.9)
                                    Text("Generating…")
                                        .font(Theme.Font.headline)
                                } else {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 14, weight: .semibold))
                                    Text("Generate")
                                        .font(Theme.Font.headline)
                                }
                            }
                            .foregroundStyle(Theme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        .disabled(!canGenerate)
                    }
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            }

            // Generated exercise preview
            if !generatedExercises.isEmpty {
                generatedPreviewSection
            }
        }
    }

    // MARK: - Generated Preview

    private var generatedPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("EXERCISES (\(generatedExercises.count))")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Button {
                    generatedExercises = []
                    aiErrorMessage = nil
                } label: {
                    Text("Regenerate")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Spacing.xs)

            // Exercise rows — plain VStack so parent ScrollView scrolls correctly
            VStack(spacing: 6) {
                ForEach($generatedExercises) { $ex in
                    templateExerciseRow(ex: $ex)
                }
            }

            // Add Exercise button
            Button { showAIExercisePicker = true } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Add Exercise")
                        .font(Theme.Font.callout)
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glass)
            .tint(Theme.accent)

            // Confirm & Save
            Button {
                Task { await saveAITemplate() }
            } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    if isSaving {
                        ProgressView().tint(Theme.textPrimary).scaleEffect(0.9)
                        Text("Saving…")
                            .font(Theme.Font.headline)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Confirm & Save Template")
                            .font(Theme.Font.headline)
                    }
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accent)
            .disabled(generatedExercises.isEmpty || isSaving)
        }
    }

    @ViewBuilder
    private func templateExerciseRow(ex: Binding<ParsedExercise>) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            // Exercise name + muscle group
            VStack(alignment: .leading, spacing: 3) {
                Text(ex.wrappedValue.name)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                let mg = ex.wrappedValue.muscleGroup
                if !mg.isEmpty {
                    Text(mg.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Tappable set count label
            Button {
                setCountEditId = ex.wrappedValue.id
            } label: {
                let label = selectedType == .stretch
                    ? holdLabel(for: ex.wrappedValue)
                    : "\(ex.wrappedValue.sets.count) sets"
                Text(label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(selectedType == .stretch ? Theme.accentStretching : Theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)

            // Trash
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    generatedExercises.removeAll { $0.id == ex.wrappedValue.id }
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "FF3B30").opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .alert("Sets for \(ex.wrappedValue.name)",
               isPresented: Binding(
                   get: { setCountEditId == ex.wrappedValue.id },
                   set: { if !$0 { setCountEditId = nil } }
               )
        ) {
            Stepper("\(ex.wrappedValue.sets.count) sets",
                    value: Binding(
                        get: { ex.wrappedValue.sets.count },
                        set: { newCount in
                            let current = ex.wrappedValue.sets.count
                            if newCount > current {
                                for i in current..<newCount {
                                    ex.sets.wrappedValue.append(ParsedSet(setNumber: i + 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false))
                                }
                            } else if newCount < current && newCount >= 1 {
                                ex.sets.wrappedValue = Array(ex.sets.wrappedValue.prefix(newCount))
                            }
                        }
                    ),
                    in: 1...10)
            Button("Done") { setCountEditId = nil }
        }
    }

    private func holdLabel(for ex: ParsedExercise) -> String {
        let count = ex.sets.count
        let secs = ex.sets.first?.holdDurationSeconds ?? 30
        let secLabel = secs >= 60 ? "\(secs / 60)m \(secs % 60)s" : "\(secs)s"
        return "\(count)×\(secLabel)"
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
            aiErrorMessage = "Could not generate exercises. Try adding more detail about what you want to do."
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
            title: trimmedName.isEmpty ? "AI Template" : trimmedName,
            workoutType: selectedType.apiValue,
            workoutSubtype: nil,
            exercises: generatedExercises
        )

        if let template = await ExerciseService.shared.createLiftTemplateFromParsed(parsed, userId: userId) {
            clearDraft()
            isSaving = false
            onCreated(template)
            dismiss()
            // Reload list in background — don't block dismissal
            Task { await ExerciseService.shared.loadTemplates(userId: userId) }
        } else {
            isSaving = false
            aiErrorMessage = "Could not save template. Please try again."
        }
    }

    private func createManualTemplate() async {
        dismissKeyboard()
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
        }
    }

    // MARK: - Draft Persistence

    private func saveDraft() {
        let ud = UserDefaults.standard
        ud.set(name,                 forKey: DraftKey.name)
        ud.set(selectedType.rawValue, forKey: DraftKey.type)
        ud.set(showAIPath,           forKey: DraftKey.showAI)
        ud.set(aiPrompt,             forKey: DraftKey.prompt)
        if let data = try? JSONEncoder().encode(generatedExercises) {
            ud.set(data, forKey: DraftKey.exercises)
        }
    }

    private func restoreDraft() {
        let ud = UserDefaults.standard
        guard let savedName = ud.string(forKey: DraftKey.name), !savedName.isEmpty else { return }
        name = savedName
        if let rawType = ud.string(forKey: DraftKey.type),
           let option = WorkoutTypeOption(rawValue: rawType) {
            selectedType = option
        }
        showAIPath = ud.bool(forKey: DraftKey.showAI)
        aiPrompt = ud.string(forKey: DraftKey.prompt) ?? ""
        if let data = ud.data(forKey: DraftKey.exercises),
           let exercises = try? JSONDecoder().decode([ParsedExercise].self, from: data) {
            generatedExercises = exercises
        }
    }

    private func clearDraft() {
        let ud = UserDefaults.standard
        ud.removeObject(forKey: DraftKey.name)
        ud.removeObject(forKey: DraftKey.type)
        ud.removeObject(forKey: DraftKey.showAI)
        ud.removeObject(forKey: DraftKey.prompt)
        ud.removeObject(forKey: DraftKey.exercises)
    }
}
