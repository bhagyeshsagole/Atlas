import SwiftUI

// MARK: - StretchQuickStartSheet
// Two-path entry for "Log Stretching": AI-describe or manually select exercises.
// Uses purple accent and calls parseStretchTemplatePrompt for AI generation.

struct StretchQuickStartSheet: View {

    let userId: UUID
    let onReady: (WorkoutLoggerService) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var showAIPath = false
    @State private var aiPrompt: String = ""
    @State private var isGenerating = false
    @State private var generatedExercises: [ParsedExercise] = []
    @State private var aiError: String? = nil
    @State private var isStarting = false
    @State private var showExercisePicker = false
    @State private var selectedExercises: [Exercise] = []

    private let accent = Theme.accentStretching

    private var canGenerate: Bool {
        !aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.sm)

                    if !showAIPath && selectedExercises.isEmpty {
                        VStack(spacing: Theme.Spacing.sm) {
                            aiButton
                            manualButton
                        }
                    } else if showAIPath {
                        aiFlowSection
                    } else {
                        manualPreviewSection
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Log Stretching")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(showAIPath || !selectedExercises.isEmpty ? "Back" : "Cancel") {
                        if showAIPath {
                            withAnimation { showAIPath = false; generatedExercises = []; aiError = nil }
                        } else if !selectedExercises.isEmpty {
                            selectedExercises = []
                        } else {
                            dismiss()
                        }
                    }
                    .tint(accent)
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(userId: userId) { exercise in
                    if !selectedExercises.contains(where: { $0.id == exercise.id }) {
                        withAnimation { selectedExercises.append(exercise) }
                    }
                }
                .presentationBackground(Color.black)
            }
        }
    }

    // MARK: - AI Button

    private var aiButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showAIPath = true }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accent.opacity(0.18))
                        .frame(width: 52, height: 52)
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build with AI")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Describe your session, AI builds the routine with timings")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .stroke(accent.opacity(0.3), lineWidth: 1)
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Manual Button

    private var manualButton: some View {
        Button {
            showExercisePicker = true
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.textSecondary.opacity(0.12))
                        .frame(width: 52, height: 52)
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Select Stretches")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Pick from your exercise library")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - AI Flow

    @ViewBuilder
    private var aiFlowSection: some View {
        VStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("DESCRIBE YOUR SESSION")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Spacing.xs)

                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    TextEditor(text: $aiPrompt)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 90)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                        .overlay(alignment: .topLeading) {
                            if aiPrompt.isEmpty {
                                Text("e.g. Posture reset — wall posture hold 2×45s, chin tucks 2×12, hip flexor 45s per side")
                                    .font(Theme.Font.callout)
                                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
                                    .padding(.horizontal, Theme.Spacing.sm)
                                    .padding(.top, 10)
                                    .allowsHitTesting(false)
                            }
                        }

                    if let err = aiError {
                        Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                    }

                    if generatedExercises.isEmpty {
                        Button {
                            Task { await generateExercises() }
                        } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                if isGenerating {
                                    ProgressView().tint(Theme.textPrimary).scaleEffect(0.9)
                                    Text("Generating…").font(Theme.Font.headline)
                                } else {
                                    Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                                    Text("Generate").font(Theme.Font.headline)
                                }
                            }
                            .foregroundStyle(Theme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(accent)
                        .disabled(!canGenerate)
                    }
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            }

            if !generatedExercises.isEmpty {
                aiPreviewSection
            }
        }
    }

    private var aiPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("STRETCHES (\(generatedExercises.count))")
                    .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { generatedExercises = []; aiError = nil } label: {
                    Text("Regenerate").font(Theme.Font.micro).foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Spacing.xs)

            VStack(spacing: 6) {
                ForEach(generatedExercises) { ex in
                    stretchExerciseRow(ex: ex)
                }
            }

            Button {
                Task { await startAISession() }
            } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    if isStarting {
                        ProgressView().tint(Theme.textPrimary).scaleEffect(0.9)
                        Text("Starting…").font(Theme.Font.headline)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                        Text("Start Session").font(Theme.Font.headline)
                    }
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glassProminent)
            .tint(accent)
            .disabled(generatedExercises.isEmpty || isStarting)
        }
    }

    @ViewBuilder
    private func stretchExerciseRow(ex: ParsedExercise) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ex.name)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ex.muscleGroup.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " "))
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            let holdLabel = holdSummary(for: ex)
            Text(holdLabel)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(accent.opacity(0.12), in: Capsule())

            Button {
                withAnimation { generatedExercises.removeAll { $0.id == ex.id } }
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
    }

    private func holdSummary(for ex: ParsedExercise) -> String {
        let sets = ex.sets
        guard !sets.isEmpty else { return "\(ex.sets.count) sets" }
        let count = sets.count
        let secs = sets.first?.holdDurationSeconds ?? 30
        let secLabel = secs >= 60 ? "\(secs / 60)m \(secs % 60)s" : "\(secs)s"
        return "\(count)×\(secLabel)"
    }

    // MARK: - Manual Preview

    private var manualPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("SELECTED (\(selectedExercises.count))")
                    .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { showExercisePicker = true } label: {
                    Label("Add More", systemImage: "plus")
                        .font(Theme.Font.micro).foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Spacing.xs)

            VStack(spacing: 6) {
                ForEach(selectedExercises) { ex in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ex.name).font(Theme.Font.headline).foregroundStyle(Theme.textPrimary)
                            Text(ex.muscle_group.capitalized).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Button {
                            withAnimation { selectedExercises.removeAll { $0.id == ex.id } }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.textSecondary.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
            }

            Button {
                Task { await startManualSession() }
            } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                    Text("Start Session").font(Theme.Font.headline)
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glassProminent)
            .tint(accent)
            .disabled(selectedExercises.isEmpty)
        }
    }

    // MARK: - Actions

    private func generateExercises() async {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let prompt = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        aiError = nil
        isGenerating = true
        defer { isGenerating = false }

        guard let parsed = await WorkoutParserService.shared.parseStretchTemplatePrompt(prompt),
              !parsed.exercises.isEmpty else {
            aiError = "Could not generate stretches. Try describing specific exercises or durations."
            return
        }
        withAnimation(.easeOut(duration: 0.3)) { generatedExercises = parsed.exercises }
    }

    private func startAISession() async {
        guard !generatedExercises.isEmpty else { return }
        isStarting = true
        defer { isStarting = false }

        let logger = WorkoutLoggerService(name: "Stretching Session", workoutType: "stretch")
        let service = ExerciseService.shared
        if service.exercises.isEmpty { await service.loadExercises(userId: userId) }

        for ex in generatedExercises {
            let key = ex.name.lowercased().trimmingCharacters(in: .whitespaces)
            let resolved: Exercise
            if let existing = service.exercises.first(where: { $0.name.lowercased().trimmingCharacters(in: .whitespaces) == key }) {
                resolved = existing
            } else {
                // Exercise not in library — create it on-the-fly so the session has something to show
                let created = await service.createExercise(
                    name: ex.name,
                    muscleGroup: ex.muscleGroup.isEmpty ? "flexibility" : ex.muscleGroup,
                    category: "stretching",
                    userId: userId
                )
                guard let created else { continue }
                resolved = created
            }
            await logger.addExercise(resolved, userId: userId)
            // Pre-populate sets with hold durations from parsed data
            if let loggedEx = logger.exercises.last, loggedEx.exercise.id == resolved.id, !ex.sets.isEmpty {
                for parsedSet in ex.sets {
                    let secs = parsedSet.holdDurationSeconds ?? 30
                    loggedEx.sets.append(LoggedSet(
                        id: UUID(),
                        weightText: "",
                        repsText: "\(secs)",
                        isWarmup: false,
                        isEachHand: false
                    ))
                }
            }
        }
        onReady(logger)
    }

    private func startManualSession() async {
        let logger = WorkoutLoggerService(name: "Stretching Session", workoutType: "stretch")
        for ex in selectedExercises {
            await logger.addExercise(ex, userId: userId)
        }
        onReady(logger)
    }
}
