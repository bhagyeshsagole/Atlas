import SwiftUI

/// Which muscles the last seven days reached, and how rested they are.
struct MuscleWeekPage: View {
    let stores: AthleteStores
    var now = Date.now
    @State private var muscle: String?

    var body: some View {
        AtlasPage {
            AthleteState(state: stores.strength.muscles, name: "sets", retry: { await stores.history.load(force: true) }) { weeks in
                figure(weeks)
                if let row = weeks.first(where: { $0.muscle == muscle }) {
                    AtlasSection("Sets for \(row.muscle.athleteTitle.lowercased())") { VStack(spacing: 0) { contributions(row.muscle) } } more: { Button("All muscles") { muscle = nil } }
                } else {
                    VStack(spacing: 0) {
                        ForEach(weeks) { week in
                            Button { withAnimation(.smooth(duration: 0.25)) { muscle = week.muscle }; HapticPlayer.shared.play(.tick) } label: {
                                AtlasRow(week.muscle.athleteTitle, detail: "About \(week.rested)% rested", value: sets(week.sets), opens: true)
                            }.buttonStyle(PressStyle())
                        }
                    }
                }
                Text("Last seven days. A muscle that only helps counts half a set. Rest is an estimate over 72 hours.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            } empty: {
                EmptyPicture(picture: .week([], palette: Look.shared.palette), sentence: "No working sets in the last seven days.")
            }
        }
        .navigationTitle("Muscle week").navigationBarTitleDisplayMode(.inline)
    }

    private func sets(_ count: Double) -> String { "\(count.formatted()) \(count == 1 ? "set" : "sets")" }

    private func figure(_ weeks: [MuscleWeek]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            BodyPicture(picture: .week(weeks, palette: Look.shared.palette), muscle: $muscle) { name in "\(name.athleteTitle), \(sets(weeks.first { $0.muscle == name }?.sets ?? 0))" }
                .frame(maxWidth: .infinity).containerRelativeFrame(.vertical) { height, _ in min(height * 0.45, 380) }
            let row = weeks.first { $0.muscle == muscle }, most = weeks.max { $0.sets < $1.sets }
            if let muscle {
                Text(row.map { "\(muscle.athleteTitle) got \(sets($0.sets)) and is about \($0.rested)% rested." } ?? "No sets for \(muscle.athleteTitle.lowercased()) in seven days.").font(.title3)
            } else if let most { Text("\(most.muscle.athleteTitle) got the most, \(sets(most.sets)).").font(.title3) }
        }
    }

    @ViewBuilder private func contributions(_ muscle: String) -> some View {
        let history = stores.history.current, start = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now
        let found = history.sets.filter { set in
            guard set.kind.isWorking, set.date > start, set.date <= now, let movement = history.movements[set.exercise] else { return false }
            return movement.primary == muscle || movement.secondary.contains(muscle)
        }
        ForEach(found) { set in
            if let exercise = history.exercises[set.exercise] {
                NavigationLink { LiftProgress(stores: stores, id: set.exercise) } label: {
                    AtlasRow(exercise.name, detail: WorkoutLook.when(set.date) + (exercise.movement.primary == muscle ? "" : ", half a set"), value: "\(stores.strength.displayMass(set.kg)) × \(set.reps)", opens: true)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}
