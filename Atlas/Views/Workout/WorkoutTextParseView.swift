import OSLog
import SwiftUI

/// Pasted notes become exercises and sets, which can be corrected before they are saved.
struct WorkoutTextParseView: View {
    let hkWorkout: WorkoutFeedItem
    let userId: UUID
    /// Set when the workout already has exercises.
    let existingContext: AtlasWorkoutContext?
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(UserPreferences.self) private var prefs
    @State private var parser = WorkoutParserService.shared
    @State private var rawText = ""
    @State private var parseError: String?
    @State private var parsed: ParsedWorkout?
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            AtlasForm {
                if let parsed = Binding($parsed) { result(parsed) } else { notes }
            }
            .navigationTitle(existingContext == nil ? "From your notes" : "Edit exercises").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                if parsed != nil {
                    ToolbarItem(placement: .confirmationAction) { if parser.isSaving { ProgressView() } else { Button("Save") { Task { await save() } } } }
                }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom(isCalm: true) }
        .onAppear {
            guard parsed == nil, let context = existingContext else { return }
            parsed = ParsedWorkout(title: context.title, workoutType: context.workoutType, workoutSubtype: context.workoutSubtype, exercises: context.exercises)
        }
    }

    @ViewBuilder private var notes: some View {
        Section {
            TextField("Pull-ups\n8, 7, 6 at bodyweight\n\nLat pulldown\n3 sets of 8 at 60 kg", text: $rawText, axis: .vertical).lineLimit(8...20).accessibilityLabel("Workout notes")
        } footer: { Text("Your text goes to Claude, an AI service made by Anthropic, which sorts it into exercises and sets. You check them before anything is saved.") }
        Section {
            Button("Read my notes") { Task { await runParse() } }
                .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: parser.isParsing)).disabled(rawText.trimmed.isEmpty || parser.isParsing)
            if let parseError { Label(parseError, systemImage: "exclamationmark.triangle").font(.footnote) }
        }
        .listRowBackground(Color.clear).listRowInsets(EdgeInsets()).listRowSeparator(.hidden)
    }

    @ViewBuilder private func result(_ parsed: Binding<ParsedWorkout>) -> some View {
        Section { LabeledContent("Title") { TextField("Workout title", text: parsed.title).multilineTextAlignment(.trailing) } }
        ForEach(parsed.exercises.indices, id: \.self) { index in
            let exercise = parsed.exercises[index]
            Section {
                TextField("Exercise", text: exercise.name).font(.headline)
                ForEach(exercise.sets.indices, id: \.self) { at in setRow(exercise.sets[at], number: at + 1) }
                    .onDelete { exercise.sets.wrappedValue.remove(atOffsets: $0) }
                Button("Add a set") {
                    exercise.sets.wrappedValue.append(ParsedSet(setNumber: (exercise.sets.wrappedValue.last?.setNumber ?? 0) + 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: exercise.sets.wrappedValue.last?.isBodyweight ?? false))
                }
                Button("Remove \(exercise.name.wrappedValue)", role: .destructive) { parsed.exercises.wrappedValue.remove(at: index) }
            } header: { Text(exercise.muscleGroup.wrappedValue.replacing("_", with: " ").capitalizedFirst) }
        }
        Section {
            Button("Add an exercise") {
                parsed.exercises.wrappedValue.append(ParsedExercise(name: "New exercise", muscleGroup: "full_body", sets: [ParsedSet(setNumber: 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false)]))
            }
            Button("Start again from the notes") { self.parsed = nil }
            if let saveError { Label(saveError, systemImage: "exclamationmark.triangle").font(.footnote) }
        }
    }

    private func setRow(_ set: Binding<ParsedSet>, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: AtlasDesign.Space.tight) {
                Text("Set \(number)").foregroundStyle(AtlasDesign.Ink.secondary)
                Spacer(minLength: 0)
                if set.isBodyweight.wrappedValue { Text("Bodyweight") } else {
                    TextField("0", value: weight(set), format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 64).accessibilityLabel("Weight for set \(number)")
                    Text(prefs.weightUnit).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                TextField("0", value: set.reps, format: .number).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 44).accessibilityLabel("Reps for set \(number)")
                Text("reps").foregroundStyle(AtlasDesign.Ink.secondary)
            }
            .monospacedDigit()
            Toggle("Bodyweight", isOn: Binding { set.isBodyweight.wrappedValue } set: { isOn in
                set.isBodyweight.wrappedValue = isOn
                if isOn { (set.weightLb.wrappedValue, set.weightKg.wrappedValue) = (nil, nil) }
            })
            .font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).controlSize(.mini)
        }
    }

    /// The weight in the unit of the person. Both units are saved.
    private func weight(_ set: Binding<ParsedSet>) -> Binding<Double?> {
        let isKg = prefs.weightUnit == "kg"
        return Binding {
            if let lb = set.weightLb.wrappedValue { return isKg ? WeightConversion.kg(fromLb: lb) : lb }
            return set.weightKg.wrappedValue.map { isKg ? $0 : WeightConversion.lb(fromKg: $0) }
        } set: { value in
            set.weightKg.wrappedValue = value.map { isKg ? $0 : WeightConversion.kg(fromLb: $0) }
            set.weightLb.wrappedValue = value.map { isKg ? WeightConversion.lb(fromKg: $0) : $0 }
        }
    }

    // MARK: - Actions

    private func runParse() async {
        parseError = nil
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let result = await parser.parseWorkoutText(text)
        if let result {
            parsed = result
        } else {
            parseError = "Couldn’t read these notes. Check your connection and try again."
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
            saveError = "Couldn’t save the exercises. \(error.localizedDescription)"
            AppLogger.workout.error("[ParseView] save error: \(error)")
        }
    }
}
