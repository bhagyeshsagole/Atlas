import SwiftUI

/// Weekly targets by kind of workout, and what the training tools need to know.
struct TrainingSettings: View {
    let account: UUID
    @Environment(UserPreferences.self) private var prefs

    private var unused: [WorkoutTrackType] {
        let used = Set(prefs.trackedWorkoutEntries.map(\.type))
        return WorkoutTrackType.allCases.filter { !used.contains($0) }
    }

    var body: some View {
        @Bindable var prefs = prefs
        AtlasForm {
            Section {
                ForEach($prefs.trackedWorkoutEntries) { $entry in
                    Stepper(value: $entry.weeklyTarget, in: 1...14) {
                        HStack {
                            Text(entry.type.displayName)
                            Spacer()
                            Text(entry.weeklyTarget == 1 ? "Once" : "\(entry.weeklyTarget) times").foregroundStyle(AtlasDesign.Ink.secondary).monospacedDigit()
                        }
                    }
                    .swipeActions { Button("Remove", role: .destructive) { remove(entry) } }
                    .accessibilityAction(named: "Remove") { remove(entry) }
                }
                if !unused.isEmpty {
                    Menu("Add a kind of workout") {
                        ForEach(unused) { type in Button(type.displayName, systemImage: type.icon) { prefs.trackedWorkoutEntries.append(TrackedWorkoutEntry(type: type, weeklyTarget: 3)) } }
                    }
                }
            } header: { Text("Each week") } footer: { Text("Your week counts finished workouts toward these targets. Swipe a row to remove it.") }
            if let stores = AthleteSession.shared.stores, stores.account == account, stores.sharing.scope.canEdit {
                Section("What you train with") {
                    if stores.today.disciplines.shows(.lifting) { NavigationLink("Gyms and plates") { GymSettings(store: stores.strength) } }
                    if stores.today.disciplines.shows(.bouldering) || stores.today.disciplines.shows(.ropeClimbing) { NavigationLink("Grade scales") { GradeSettings(climbing: stores.climbing) } }
                    NavigationLink("Training modes") { TrainingModes(recovery: stores.recovery) }
                }
            }
        }
        .navigationTitle("Training").navigationBarTitleDisplayMode(.inline)
    }

    private func remove(_ entry: TrackedWorkoutEntry) { prefs.trackedWorkoutEntries.removeAll { $0.id == entry.id } }
}
