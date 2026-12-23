import OSLog
import SwiftUI

// MARK: - WorkoutTextParseView
// Paste workout text → AI parses → editable preview → save to Supabase.

struct WorkoutTextParseView: View {

    let hkWorkout: WorkoutFeedItem
    let userId: UUID
    /// Non-nil when editing existing context
    let existingContext: AtlasWorkoutContext?
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs
    @State private var parser = WorkoutParserService.shared

    // Input state
    @State private var rawText: String = ""
    @State private var parseError: String? = nil

    // Parsed result (editable)
    @State private var parsed: ParsedWorkout? = nil

    // Save state
    @State private var saveError: String? = nil

    var body: some View {
        NavigationStack {
            Group {
                if let parsed = Binding($parsed) {
                    parsedPreview(parsed: parsed)
                } else {
                    pasteInputView
                }
            }
            .atlasBackground()
            .navigationTitle(existingContext != nil ? "Edit Context" : "Paste Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.accent)
                }
                if parsed != nil {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            Task { await save() }
                        } label: {
                            if parser.isSaving {
                                ProgressView().tint(Theme.accent)
                            } else {
                                Text("Save")
                                    .font(Theme.Font.headline)
                            }
                        }
                        .disabled(parser.isSaving)
                        .tint(Theme.accent)
                    }
                }
            }
        }
        .presentationBackground(Theme.background)
        .onAppear {
            // If editing, pre-load existing context as ParsedWorkout
            if let ctx = existingContext {
                parsed = ParsedWorkout(
                    title: ctx.title,
                    workoutType: ctx.workoutType,
                    workoutSubtype: ctx.workoutSubtype,
                    exercises: ctx.exercises
                )
            }
        }
    }

    // MARK: - Paste Input

    private var pasteInputView: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.md) {
                Spacer().frame(height: Theme.Spacing.xs)

                GlassEffectContainer {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        Text("PASTE WORKOUT NOTES")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)

                        TextField(
                            "Paste or type your workout details...\n\nPull-ups\nS1: BW × 8\nS2: BW × 7\n\nLat Pulldown\nS1: 104.3 kg | 230 lb × 8",
                            text: $rawText,
                            axis: .vertical
                        )
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(8...20)
                        .tint(Theme.accent)

                        Button {
                            Task { await runParse() }
                        } label: {
                            if parser.isParsing {
                                HStack(spacing: Theme.Spacing.xs) {
                                    ProgressView().tint(Theme.accentSecondary).scaleEffect(0.85)
                                    Text("Parsing…")
                                        .font(Theme.Font.callout)
                                        .foregroundStyle(Theme.accentSecondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, Theme.Spacing.xs)
                            } else {
                                Label("Parse with AI", systemImage: "sparkles")
                                    .font(Theme.Font.callout)
                                    .foregroundStyle(Theme.accentSecondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, Theme.Spacing.xs)
                            }
                        }
                        .buttonStyle(.glass)
                        .tint(Theme.accent)
                        .disabled(rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parser.isParsing)
                    }
                    .padding(Theme.Spacing.md)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                }

                if let err = parseError {
                    Text(err)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                        .padding(.horizontal, Theme.Spacing.md)
                }

                Spacer().frame(height: 40)
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    // MARK: - Parsed Preview (editable)

    private func parsedPreview(parsed: Binding<ParsedWorkout>) -> some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.md) {
                Spacer().frame(height: Theme.Spacing.xs)

                // Title
                GlassEffectContainer {
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        Text("WORKOUT TITLE")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                        TextField("Workout title", text: parsed.title)
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                    }
                    .padding(Theme.Spacing.md)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
                }

                // Exercises
                ForEach(parsed.exercises.indices, id: \.self) { exIdx in
                    exerciseCard(exercise: parsed.exercises[exIdx], exIdx: exIdx, parsed: parsed)
                }

                // Add Exercise
                Button {
                    parsed.exercises.wrappedValue.append(
                        ParsedExercise(name: "New Exercise", muscleGroup: "full_body", sets: [
                            ParsedSet(setNumber: 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false)
                        ])
                    )
                } label: {
                    Label("Add Exercise", systemImage: "plus.circle")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.accentSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Theme.Spacing.sm)
                }
                .buttonStyle(.glass)
                .tint(Theme.accent)

                if let err = saveError {
                    Text(err)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.readinessRed)
                        .padding(.horizontal, Theme.Spacing.md)
                }

                // Re-parse button
                Button {
                    withAnimation { self.parsed = nil }
                } label: {
                    Text("Re-paste / Edit Text")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .padding(.top, Theme.Spacing.xs)

                Spacer().frame(height: 60)
            }
            .padding(.horizontal, Theme.Spacing.md)
        }
    }

    // MARK: - Exercise Card

    private func exerciseCard(exercise: Binding<ParsedExercise>, exIdx: Int, parsed: Binding<ParsedWorkout>) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {

                // Exercise header
                HStack(spacing: Theme.Spacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Exercise name", text: exercise.name)
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                            .tint(Theme.accent)
                        Text(exercise.muscleGroup.wrappedValue.replacingOccurrences(of: "_", with: " ").capitalized)
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        parsed.exercises.wrappedValue.remove(at: exIdx)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.textSecondary.opacity(0.5))
                            .font(.system(size: 18))
                    }
                    .buttonStyle(.plain)
                }

                Divider().background(Theme.textSecondary.opacity(0.1))

                // Sets
                ForEach(exercise.sets.indices, id: \.self) { setIdx in
                    setRow(set: exercise.sets[setIdx], setIdx: setIdx, exercise: exercise)
                }

                // Add set
                Button {
                    let nextNum = (exercise.sets.wrappedValue.last?.setNumber ?? 0) + 1
                    exercise.sets.wrappedValue.append(
                        ParsedSet(setNumber: nextNum, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false)
                    )
                } label: {
                    Label("Add Set", systemImage: "plus")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.accentSecondary)
                        .padding(.top, 2)
                }
                .buttonStyle(.plain)
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Set Row

    private func setRow(set: Binding<ParsedSet>, setIdx: Int, exercise: Binding<ParsedExercise>) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text("S\(set.setNumber.wrappedValue)")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
                .frame(width: 24, alignment: .leading)

            bodyweightPill(set: set)

            if !set.isBodyweight.wrappedValue {
                // Weight field
                weightField(set: set)
            }

            Text("×")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)

            // Reps field
            TextField("0", value: set.reps, format: .number)
                .keyboardType(.numberPad)
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .tint(Theme.accent)
                .frame(width: 44)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.sm).fill(Color.white.opacity(0.06)))

            Text("reps")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)

            Spacer()

            Button {
                exercise.sets.wrappedValue.remove(at: setIdx)
            } label: {
                Image(systemName: "minus.circle")
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
                    .font(.system(size: 16))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func bodyweightPill(set: Binding<ParsedSet>) -> some View {
        Button {
            let newValue = !set.isBodyweight.wrappedValue
            set.isBodyweight.wrappedValue = newValue
            if newValue {
                set.weightLb.wrappedValue = nil
                set.weightKg.wrappedValue = nil
            }
        } label: {
            Text("BW")
                .font(Theme.Font.micro)
                .foregroundStyle(set.isBodyweight.wrappedValue ? Theme.accentSecondary : Theme.textSecondary)
                .frame(width: 32, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                        .fill(set.isBodyweight.wrappedValue ? Theme.accent.opacity(0.22) : Color.white.opacity(0.06))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Bodyweight")
        .accessibilityValue(set.isBodyweight.wrappedValue ? "On" : "Off")
    }

    @ViewBuilder
    private func weightField(set: Binding<ParsedSet>) -> some View {
        let displayWeightBinding = Binding<Double?>(
            get: {
                if let lb = set.weightLb.wrappedValue {
                    return prefs.weightUnit == "kg" ? lb * WeightConversion.kgPerLb : lb
                }
                if let kg = set.weightKg.wrappedValue {
                    return prefs.weightUnit == "kg" ? kg : kg * WeightConversion.lbPerKg
                }
                return nil
            },
            set: { newValue in
                guard let value = newValue else {
                    set.weightLb.wrappedValue = nil
                    set.weightKg.wrappedValue = nil
                    return
                }
                if prefs.weightUnit == "kg" {
                    set.weightKg.wrappedValue = value
                    set.weightLb.wrappedValue = value / WeightConversion.kgPerLb
                } else {
                    set.weightLb.wrappedValue = value
                    set.weightKg.wrappedValue = value * WeightConversion.kgPerLb
                }
            }
        )

        HStack(spacing: 4) {
            TextField("0", value: displayWeightBinding, format: .number)
                .keyboardType(.decimalPad)
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.accentLifting)
                .tint(Theme.accent)
                .frame(width: 52)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.sm).fill(Theme.accentLifting.opacity(0.08)))
            Text(prefs.weightUnit)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    // MARK: - Actions

    private func runParse() async {
        parseError = nil
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let result = await parser.parseWorkoutText(text)
        if let result {
            withAnimation(.easeOut(duration: 0.25)) { parsed = result }
        } else {
            parseError = "Could not parse. Check your connection and try again."
        }
    }

    private func save() async {
        guard let current = parsed else { return }
        saveError = nil

        do {
            try await parser.saveParsedWorkout(current, userId: userId, hkWorkout: hkWorkout)
            onSaved()
            dismiss()
        } catch {
            saveError = "Failed to save. \(error.localizedDescription)"
            AppLogger.workout.error("[ParseView] save error: \(error)")
        }
    }
}
