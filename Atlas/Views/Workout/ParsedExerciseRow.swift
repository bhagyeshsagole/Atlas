import SwiftUI

/// An exercise that AI suggested: its name, how many sets, and a way to drop it.
struct ParsedExerciseRow: View {
    @Binding var exercise: ParsedExercise
    /// Stretches show how long each hold lasts.
    var isStretch = false
    let remove: () -> Void

    private func words(_ count: Int) -> String {
        guard isStretch else { return count == 1 ? "1 set" : "\(count) sets" }
        let seconds = exercise.sets.first?.holdDurationSeconds ?? 30
        return "\(count) × " + (seconds >= 60 ? "\(Units.clock(Double(seconds))) min" : "\(seconds) s")
    }

    var body: some View {
        HStack(spacing: 0) {
            AtlasRow(exercise.name, detail: exercise.muscleGroup.isEmpty ? nil : exercise.muscleGroup.athleteTitle)
            Menu(words(exercise.sets.count)) { ForEach(1...10, id: \.self) { count in Button(words(count)) { change(to: count) } } }
                .frame(minHeight: 44).accessibilityLabel("\(words(exercise.sets.count)) of \(exercise.name)")
            Button("Remove \(exercise.name)", systemImage: "xmark") { withAnimation(.smooth(duration: 0.2)) { remove() } }
                .labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary).buttonStyle(PressStyle())
        }
    }

    private func change(to count: Int) {
        let now = exercise.sets.count
        if count <= now {
            exercise.sets = Array(exercise.sets.prefix(count))
        } else if let last = exercise.sets.last, isStretch {
            // More holds of the same length.
            exercise.sets += (now..<count).map { number in
                ParsedSet(setNumber: number + 1, weightKg: nil, weightLb: nil, reps: last.reps, isBodyweight: last.isBodyweight, holdDurationSeconds: last.holdDurationSeconds)
            }
        } else {
            exercise.sets += (now..<count).map { ParsedSet(setNumber: $0 + 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false) }
        }
    }
}
