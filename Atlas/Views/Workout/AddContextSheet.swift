import SwiftUI

/// Adds exercises to a workout that came from Apple Health, from pasted notes or by hand.
struct AddContextSheet: View {
    let hkWorkout: WorkoutFeedItem
    let userId: UUID
    /// Set when the workout already has exercises.
    let existingContext: AtlasWorkoutContext?
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var way: Way?

    private enum Way: Identifiable { case notes, byHand; var id: Self { self } }

    var body: some View {
        AtlasSheet(existingContext == nil ? "Add exercises" : "Edit exercises", done: "Cancel") {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                Text(hkWorkout.title).font(.title2)
                Text(WorkoutLook.when(hkWorkout.startedAt)).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            VStack(spacing: 0) {
                Button { way = .notes } label: { AtlasRow("From your notes", detail: "Paste or type them. Claude, an AI service made by Anthropic, sorts them into exercises and sets", opens: true) { PartBadge(role: .training, symbol: "text.alignleft") } }
                Button { way = .byHand } label: { AtlasRow("By hand", detail: "Add exercises, sets, reps and weights", opens: true) { PartBadge(role: .training, symbol: "dumbbell") } }
            }
            .buttonStyle(PressStyle())
        }
        .sheet(item: $way) { way in
            switch way {
            case .notes: WorkoutTextParseView(hkWorkout: hkWorkout, userId: userId, existingContext: existingContext, onSaved: finish)
            case .byHand: HKWorkoutManualEntrySheet(hkWorkout: hkWorkout, userId: userId, onSaved: finish).presentationBackground { AtlasRoom(isCalm: true) }
            }
        }
    }

    private func finish() {
        onSaved()
        dismiss()
    }
}
