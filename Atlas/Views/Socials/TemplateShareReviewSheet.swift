import SwiftUI

struct TemplateShareReviewSheet: View {
    let share: SocialShare
    @State var payload: TemplateSharePayload
    let userId: String
    @State private var picking = false

    var body: some View {
        ShareReview(share: share, title: "Review template", from: "From", accept: "Add to my templates", payload: .template(payload), canAccept: !payload.exercises.isEmpty && !payload.name.trimmed.isEmpty, userId: userId) {
            Section("Name") { TextField("Template name", text: $payload.name) }
            Section {
                ForEach($payload.exercises) { $exercise in
                    Stepper(value: $exercise.default_sets, in: 1...20) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(exercise.exercise_name)
                            Text(TrendWords.count(exercise.default_sets, "set", "sets")).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                }
                .onDelete { payload.exercises.remove(atOffsets: $0) }
                Button("Add an exercise", systemImage: "plus") { picking = true }
            } header: { Text("Exercises") } footer: {
                Text(payload.exercises.isEmpty ? "Add at least one exercise to save this template." : "Swipe an exercise to remove it.")
            }
        }
        .sheet(isPresented: $picking) {
            if let account = UUID(uuidString: userId) {
                ExercisePicker(userId: account) { add($0) }.presentationBackground { AtlasRoom(isCalm: true) }
            }
        }
    }

    private func add(_ exercise: Exercise) {
        let name = exercise.name.trimmed
        guard !payload.exercises.contains(where: { $0.exercise_name.trimmed.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { return }
        payload.exercises.append(.init(exercise_name: exercise.name, muscle_group: exercise.muscle_group, category: exercise.category, default_sets: 3))
    }
}
