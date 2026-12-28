import SwiftUI

/// Words and numbers the pages about longer periods share.
@MainActor
enum TrendWords {
    private static var usesMiles: Bool { UserPreferences.shared.distanceUnit == "mi" }
    static var unit: String { usesMiles ? "mi" : "km" }
    static func units(_ km: Double) -> Double { usesMiles ? Units.miles(km: km) : km }
    static func distance(_ km: Double) -> String { "\(Words.tenth(units(km))) \(unit)" }
    static func pace(_ secondsPerKm: Int) -> String { UserPreferences.shared.displayPace(secondsPerKm) }
    static func count(_ number: Int, _ one: String, _ many: String) -> String { "\(number.formatted()) \(number == 1 ? one : many)" }

    /// The time a bar stands for.
    static func bar(_ interval: DateInterval, _ period: StatsPeriod) -> String {
        switch period {
        case .week: return interval.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .month:
            let last = Calendar.current.date(byAdding: .day, value: -1, to: interval.end) ?? interval.start
            return Calendar.current.isDate(last, inSameDayAs: interval.start) ? interval.start.formatted(.dateTime.month(.abbreviated).day())
                : "\(interval.start.formatted(.dateTime.month(.abbreviated).day())) to \(last.formatted(.dateTime.day()))"
        case .year, .overall: return interval.start.formatted(.dateTime.month(.wide).year())
        }
    }
}

extension StatsPeriod {
    func interval(_ anchor: Date) -> DateInterval { trainingPeriod(anchor: anchor).interval() }
    func bars(_ anchor: Date) -> [DateInterval] { trainingPeriod(anchor: anchor).bars() }
}

/// The top of a page about a longer period: which one, the number, one sentence and the dots.
struct TrendLead: View {
    @Binding var period: StatsPeriod
    @Binding var anchor: Date
    @Binding var chosen: Int?
    let figure: String?
    var note: String?
    let sentence: String
    let bars: [DotChart.Bar]
    let role: DotRole
    var form = DotChart.Form.amount
    var usual: ClosedRange<Double>?
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            StatsPeriodSelector(period: $period, anchor: $anchor)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                if let figure { Figure(value: figure, note: note) }
                Text(sentence).font(.title3).fixedSize(horizontal: false, vertical: true)
            }
            DotChart(bars: bars, role: role, form: form, usual: usual, name: name, tallest: 190, chosen: $chosen)
        }
        .onChange(of: period) { chosen = nil }
        .onChange(of: anchor) { chosen = nil }
    }
}

/// Opens the questions about one part of the training.
struct AskRow: View {
    let vm: ProgressViewModel
    let account: UUID?
    let topic: TrainingAnalysis.Topic
    @State private var isOpen = false

    var body: some View {
        Button { isOpen = true } label: { AtlasRow("Ask about this", detail: "An answer from your own numbers", opens: true) }
            .buttonStyle(PressStyle())
            .sheet(isPresented: $isOpen) { DetailAnalyzeSheet(vm: vm, userId: account, topic: topic) }
    }
}

extension ProgressViewModel {
    /// The workout as the detail page takes it.
    func feedItem(_ workout: ProgressWorkout) -> WorkoutFeedItem {
        WorkoutFeedItem(id: workout.id, workoutType: workout.workoutType, workoutSubtype: workout.workoutSubtype, title: workout.displayTitle, startedAt: workout.startedAt, endedAt: workout.endedAt,
                        durationSeconds: workout.durationSeconds, caloriesBurned: nil, source: sourceForWorkout(workout.id), runStats: runStats(for: workout.id), liftStats: liftStats(for: workout.id),
                        notes: nil, appleHealthId: workout.appleHealthId)
    }

    /// Logged sets of each workout, counted in one pass.
    var setCounts: [UUID: Int] {
        (sets + openedMonths.values.flatMap(\.atlas.sets)).reduce(into: [:]) { $0[$1.workout_id, default: 0] += 1 }
    }

    /// What a workout was, in a few numbers.
    func summary(_ workout: ProgressWorkout, sets: Int? = nil) -> String {
        var parts: [String] = []
        if let run = runStats(for: workout.id), run.distanceKm > 0.05 {
            parts.append(TrendWords.distance(run.distanceKm))
            if let pace = run.avgPaceSecPerKm { parts.append(TrendWords.pace(pace)) }
        }
        if let sets = sets ?? liftStats(for: workout.id)?.totalSets, sets > 0 { parts.append(TrendWords.count(sets, "set", "sets")) }
        if let kind = workout.subtypeLabel, parts.count < 2, kind != workout.displayTitle { parts.append(kind.lowercased().capitalizedFirst) }
        return parts.joined(separator: ", ")
    }
}

/// A saved workout in a list. The page around it opens it.
struct TrendWorkoutRow: View {
    let vm: ProgressViewModel
    let workout: ProgressWorkout
    var sets: Int?
    /// On a page about one day the time is enough.
    var isOneDay = false
    let open: (WorkoutFeedItem) -> Void

    var body: some View {
        let facts = vm.summary(workout, sets: sets), when = isOneDay ? Words.time(workout.startedAt) : WorkoutLook.when(workout.startedAt)
        Button { open(vm.feedItem(workout)) } label: {
            WorkoutLine(type: workout.workoutType, title: workout.displayTitle, detail: facts.isEmpty ? when : "\(when), \(facts)", value: WorkoutLook.length(workout.durationSeconds))
        }
        .buttonStyle(PressStyle())
    }
}

/// The page of all workouts of a kind in a period.
struct TrendWorkoutList: View {
    let title: String
    let vm: ProgressViewModel
    let workouts: [ProgressWorkout]
    let account: UUID?
    @State private var opened: WorkoutFeedItem?

    var body: some View {
        let counts = vm.setCounts
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(workouts) { workout in TrendWorkoutRow(vm: vm, workout: workout, sets: counts[workout.id]) { opened = $0 } }
            }
            .padding(.horizontal, AtlasDesign.Space.gutter).padding(.bottom, AtlasDesign.Space.section)
            .frame(maxWidth: AtlasDesign.Layout.readingWidth).frame(maxWidth: .infinity)
        }
        .atlasRoom()
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .opensWorkout($opened, account: account) {}
    }
}

extension View {
    func opensWorkout(_ item: Binding<WorkoutFeedItem?>, account: UUID?, changed: @escaping () -> Void) -> some View {
        navigationDestination(item: item) { workout in
            if let account { WorkoutDetailView(item: workout, userId: account, onContextSaved: changed) }
        }
    }
}
