import SwiftUI

/// Lifting over a week, a month or a year: how many sets, which sessions and which lifts.
struct LiftingDetailScreen: View {
    let vm: ProgressViewModel
    let userId: UUID?
    @State private var period = StatsPeriod.month
    @State private var anchor = Date.now
    @State private var chosen: Int?
    @State private var opened: WorkoutFeedItem?
    @State private var tracks = false

    var body: some View {
        let whole = period.interval(anchor), bars = period.bars(anchor), counts = vm.setCounts
        let sessions = vm.workouts.filter { $0.workoutType == "lift" && whole.covers($0.startedAt) }
        let lifts = vm.exerciseProgress(for: .weightTraining).filter { $0.lastHitDate.map(whole.covers) ?? false }
        let sets = sessions.compactMap { counts[$0.id] }.reduce(0, +)
        AtlasPage {
            if vm.loadFailed, let userId { LoadRetry("Couldn’t load workout history.") { await vm.load(userId: userId) } }
            TrendLead(period: $period, anchor: $anchor, chosen: $chosen, figure: sessions.isEmpty ? nil : sets.formatted(), note: sets == 1 ? "set" : "sets", sentence: sentence(sessions.count, lifts),
                      bars: bars.map { bar in
                          let inside = sessions.filter { bar.covers($0.startedAt) }, total = inside.compactMap { counts[$0.id] }.reduce(0, +)
                          return DotChart.Bar(inside.isEmpty ? nil : Double(total), name: TrendWords.bar(bar, period), text: "\(TrendWords.count(total, "set", "sets")) in \(TrendWords.count(inside.count, "session", "sessions"))")
                      }, role: .training, name: "Sets over time")
            if let chosen, bars.indices.contains(chosen) {
                let inside = sessions.filter { bars[chosen].covers($0.startedAt) }
                if !inside.isEmpty {
                    AtlasSection(TrendWords.bar(bars[chosen], period)) {
                        VStack(spacing: 0) { ForEach(inside) { workout in TrendWorkoutRow(vm: vm, workout: workout, sets: counts[workout.id]) { opened = $0 } } }
                    }
                }
            }
            VStack(spacing: 0) {
                if !sessions.isEmpty {
                    NavigationLink { TrendWorkoutList(title: "Sessions", vm: vm, workouts: sessions, account: userId) } label: { AtlasRow("Sessions", value: sessions.count.formatted(), opens: true) }
                }
                if !lifts.isEmpty {
                    NavigationLink { TrendLiftList(title: "Exercises", vm: vm, lifts: lifts, account: userId) } label: { AtlasRow("Exercises", value: lifts.count.formatted(), opens: true) }
                }
                let better = lifts.filter { $0.trend == .improving }
                if !better.isEmpty {
                    NavigationLink { TrendLiftList(title: "Getting heavier", vm: vm, lifts: better, account: userId) } label: { AtlasRow("Getting heavier", detail: "Lifts with more weight than before", value: better.count.formatted(), opens: true) }
                }
                Button { tracks = true } label: { AtlasRow("Muscle groups and goals", detail: "Every exercise with its history", opens: true) }
                AskRow(vm: vm, account: userId, topic: .lifting)
            }
            .buttonStyle(PressStyle())
        }
        .navigationTitle("Lifting").navigationBarTitleDisplayMode(.inline)
        .opensWorkout($opened, account: userId) { reload() }
        .sheet(isPresented: $tracks) { WeightTrainingDetailView(vm: vm).presentationBackground { AtlasRoom(isCalm: true) } }
        .task { if let userId { await vm.loadIfNeeded(userId: userId) } }
    }

    private func reload() { if let userId { Task { await vm.load(userId: userId) } } }

    private func sentence(_ sessions: Int, _ lifts: [ExerciseProgressItem]) -> String {
        guard sessions > 0 else { return vm.isLoading ? "Reading your workouts" : "No lifting in this period." }
        let better = lifts.filter { $0.trend == .improving }.count, days = TrendWords.count(sessions, "session", "sessions")
        return better == 0 ? "\(days), \(TrendWords.count(lifts.count, "exercise", "exercises"))." : "\(days). \(TrendWords.count(better, "lift", "lifts")) got heavier."
    }
}

/// Exercises with the weight they are at now.
struct TrendLiftList: View {
    let title: String
    let vm: ProgressViewModel
    let lifts: [ExerciseProgressItem]
    let account: UUID?

    var body: some View {
        AtlasPage {
            VStack(spacing: 0) {
                ForEach(lifts) { lift in
                    NavigationLink { ExerciseDetailView(vm: vm, item: lift, userId: account) } label: {
                        AtlasRow(lift.name, detail: lift.lastHitDate.map(Words.day), value: UserPreferences.shared.displayWeight(lift.currentWeightLb), opens: true)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
