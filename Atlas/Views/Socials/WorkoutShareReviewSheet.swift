import SwiftUI

struct WorkoutShareReviewSheet: View {
    let share: SocialShare
    @State var payload: WorkoutSharePayload
    let userId: String
    @State private var picking = false

    var body: some View {
        ShareReview(share: share, title: "Review workout", from: "From", accept: "Save workout", payload: .workout(payload), userId: userId) {
            Section {
                LabeledContent(payload.title ?? "Workout", value: payload.duration_seconds.map { Words.minutes($0 / 60) } ?? "")
                Text("Change the sets to what you did. Saving adds it to your own workouts.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            ForEach($payload.exercises) { $exercise in
                Section {
                    ForEach($exercise.sets) { $set in ShareSetRow(set: $set) }
                    Button("Remove exercise", role: .destructive) { payload.exercises.removeAll { $0.id == exercise.id } }
                } header: { Text(exercise.name) }
            }
            Section { Button("Add an exercise", systemImage: "plus") { picking = true } }
        }
        .sheet(isPresented: $picking) {
            ExercisePicker(userId: UUID(uuidString: userId) ?? UUID(), alreadyAddedIds: Set(payload.exercises.compactMap { UUID(uuidString: $0.id) })) { exercise in
                payload.exercises.append(.init(id: exercise.id.uuidString, name: exercise.name, muscle_group: exercise.muscle_group,
                                               sets: [.init(set_number: 1, weight_lb: nil, weight_kg: nil, reps: nil, is_warmup: false, is_each_hand: false)]))
            }
            .presentationBackground { AtlasRoom(isCalm: true) }
        }
    }
}

/// One set in the unit this person uses. Both units are saved, so neither goes out of date.
private struct ShareSetRow: View {
    @Binding var set: WorkoutSharePayload.ShareExercise.ShareSet
    @State private var weight = ""
    @State private var reps = ""
    private var isKg: Bool { UserPreferences.shared.weightUnit == "kg" }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Set \(set.set_number)" + (set.is_warmup ? ", warm-up" : "")).foregroundStyle(AtlasDesign.Ink.secondary)
            Spacer()
            TextField("0", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 70).accessibilityLabel("Weight")
                .onChange(of: weight) { _, text in
                    let value = TypedNumber.value(text)
                    set.weight_kg = value.map { isKg ? $0 : WeightConversion.kg(fromLb: $0) }
                    set.weight_lb = value.map { isKg ? WeightConversion.lb(fromKg: $0) : $0 }
                }
            Text(isKg ? "kg" : "lb").foregroundStyle(AtlasDesign.Ink.secondary)
            TextField("0", text: $reps).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 44).accessibilityLabel("Reps")
                .onChange(of: reps) { _, text in set.reps = Int(text) }
            Text("reps").foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .monospacedDigit().frame(minHeight: 44)
        .task {
            let value = isKg ? set.weight_kg ?? set.weight_lb.map(WeightConversion.kg(fromLb:)) : set.weight_lb ?? set.weight_kg.map(WeightConversion.lb(fromKg:))
            weight = value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...1))) } ?? ""
            reps = set.reps.map(String.init) ?? ""
        }
    }
}
