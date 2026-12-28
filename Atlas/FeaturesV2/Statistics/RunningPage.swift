import SwiftUI

/// Running over a week, a month or a year.
struct RunningDetailScreen: View {
    let vm: ProgressViewModel
    let userId: UUID?
    @State private var period = StatsPeriod.month
    @State private var anchor = Date.now
    @State private var chosen: Int?
    @State private var opened: WorkoutFeedItem?

    var body: some View {
        let whole = period.interval(anchor), bars = period.bars(anchor), log = vm.runLog, runs = log.runs(in: whole)
        let saved = Dictionary(vm.workouts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let km = RunLog.km(runs), workouts = runs.compactMap { saved[$0.id] }
        AtlasPage {
            if vm.loadFailed, let userId { LoadRetry("Couldn’t load workout history.") { await vm.load(userId: userId) } }
            TrendLead(period: $period, anchor: $anchor, chosen: $chosen, figure: runs.isEmpty ? nil : Words.tenth(TrendWords.units(km)), note: TrendWords.unit, sentence: sentence(runs),
                      bars: bars.map { bar in
                          let inside = runs.filter { bar.covers($0.start) }, distance = RunLog.km(inside)
                          return DotChart.Bar(inside.isEmpty ? nil : distance, name: TrendWords.bar(bar, period), text: "\(TrendWords.distance(distance)) in \(TrendWords.count(inside.count, "run", "runs"))")
                      }, role: .training, name: "Distance over time")
            if let chosen, bars.indices.contains(chosen) {
                let inside = workouts.filter { bars[chosen].covers($0.startedAt) }
                if !inside.isEmpty {
                    AtlasSection(TrendWords.bar(bars[chosen], period)) {
                        VStack(spacing: 0) { ForEach(inside) { workout in TrendWorkoutRow(vm: vm, workout: workout) { opened = $0 } } }
                    }
                }
            }
            if !runs.isEmpty {
                Facts([.init("Runs", runs.count.formatted()), .init("Time", RunLog.seconds(runs) > 0 ? WorkoutLook.length(RunLog.seconds(runs)) : nil), .init("Average pace", RunLog.pace(runs).map(TrendWords.pace))])
            }
            VStack(spacing: 0) {
                if !workouts.isEmpty {
                    NavigationLink { TrendWorkoutList(title: "Runs", vm: vm, workouts: workouts, account: userId) } label: { AtlasRow("All runs of this period", value: workouts.count.formatted(), opens: true) }
                }
                NavigationLink { RunProgressTrackingScreen(vm: vm, userId: userId) } label: { AtlasRow("Best times and run types", detail: "Races, longest runs and pace by type", opens: true) }
                NavigationLink { RunGoalsHubSheet(vm: vm, userId: userId) } label: { AtlasRow("Run goals", detail: "Distance, time and pace", opens: true) }
                AskRow(vm: vm, account: userId, topic: .running)
            }
            .buttonStyle(PressStyle())
        }
        .navigationTitle("Running").navigationBarTitleDisplayMode(.inline)
        .opensWorkout($opened, account: userId) { if let userId { Task { await vm.load(userId: userId) } } }
        .task {
            if let userId { await vm.loadIfNeeded(userId: userId) }
            await vm.loadHKRunStats()
        }
        .onReceive(NotificationCenter.default.publisher(for: .runGoalsDidUpdate)) { note in
            guard let userId, (note.object as? UUID).map({ $0 == userId }) ?? true else { return }
            Task { await vm.refreshRunGoals(userId: userId) }
        }
    }

    private func sentence(_ runs: [RunLog.Run]) -> String {
        guard !runs.isEmpty else { return vm.isLoading || vm.isLoadingRunStats ? "Reading your runs" : "No runs in this period." }
        if let longest = runs.compactMap(\.km).max(), runs.count > 1 { return "\(TrendWords.count(runs.count, "run", "runs")), the longest \(TrendWords.distance(longest))." }
        return TrendWords.count(runs.count, "run", "runs") + "."
    }
}

/// This week, the best times and what each kind of run looks like.
struct RunProgressTrackingScreen: View {
    let vm: ProgressViewModel
    let userId: UUID?
    @State private var opened: WorkoutFeedItem?

    var body: some View {
        let log = vm.runLog, week = log.runs(in: TrainingPeriod(length: .week, anchor: .now).interval()), km = RunLog.km(week), goal = vm.runningGoals[.distance].flatMap { log.progress(toward: $0) }
        AtlasPage {
            PageLead(picture: .bar(goal?.fraction ?? (km > 0 ? min(km / max(usualWeek(log), km), 1) : 0), .training, dots: 28, rows: 5, usual: 1, palette: Look.shared.palette),
                     meaning: "This week’s distance", figure: Words.tenth(TrendWords.units(km)), note: "\(TrendWords.unit) this week", sentence: weekSentence(week.count, goal), tallest: 90)
            AtlasSection("Goals") { RunGoalRows(vm: vm, userId: userId) }
            races(log)
            best(log)
            types(log)
        }
        .navigationTitle("Best times and types").navigationBarTitleDisplayMode(.inline)
        .opensWorkout($opened, account: userId) {}
    }

    /// The average of the last four full weeks.
    private func usualWeek(_ log: RunLog) -> Double {
        let start = TrainingPeriod(length: .week, anchor: .now).interval().start
        guard let from = Calendar.current.date(byAdding: .day, value: -28, to: start) else { return 0 }
        return RunLog.km(log.runs(in: DateInterval(start: from, end: start))) / 4
    }

    private func weekSentence(_ runs: Int, _ goal: RunLog.Progress?) -> String {
        guard let goal else { return runs == 0 ? "No runs yet this week." : TrendWords.count(runs, "run", "runs") + " so far." }
        return goal.isMet ? "Your goal of \(TrendWords.distance(goal.target)) is reached." : "\(TrendWords.distance(goal.target - goal.current)) to your goal of \(TrendWords.distance(goal.target))."
    }

    private func open(_ id: UUID) {
        guard let workout = vm.workouts.first(where: { $0.id == id }) else { return }
        opened = vm.feedItem(workout)
    }

    private func races(_ log: RunLog) -> some View {
        let times = RunLog.Race.allCases.compactMap { race in log.best(race).map { (race, $0) } }
        return AtlasSection("Race times") {
            if times.isEmpty {
                Text("Run about the length of a race once, and the time shows up here.").foregroundStyle(AtlasDesign.Ink.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(times, id: \.0) { race, time in
                        Button { open(time.run.id) } label: { AtlasRow(race.title, detail: time.isEstimate ? "Estimate from \(TrendWords.distance(time.run.km ?? race.km))" : Words.day(time.run.start), value: Units.clock(Double(time.seconds)), opens: true) }
                            .buttonStyle(PressStyle())
                    }
                }
                Text("From runs of the last 12 months between 85 and 120% of each distance.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    @ViewBuilder private func best(_ log: RunLog) -> some View {
        if log.longest != nil || log.fastest != nil || log.longestTime != nil {
            AtlasSection("Best of the last 12 months") {
                VStack(spacing: 0) {
                    if let run = log.longest, let km = run.km { record("Longest run", run, TrendWords.distance(km)) }
                    if let run = log.fastest, let pace = run.paceSecPerKm { record("Fastest pace", run, TrendWords.pace(pace), more: run.km.map { "over \(TrendWords.distance($0))" }) }
                    if let run = log.longestTime, let seconds = run.seconds { record("Longest time", run, WorkoutLook.length(seconds) ?? Units.clock(Double(seconds))) }
                }
            }
        }
    }

    private func record(_ name: String, _ run: RunLog.Run, _ value: String, more: String? = nil) -> some View {
        Button { open(run.id) } label: { AtlasRow(name, detail: [Words.day(run.start), more].compactMap(\.self).joined(separator: ", "), value: value, opens: true) }.buttonStyle(PressStyle())
    }

    /// Each kind of run with its share of the distance and its pace.
    @ViewBuilder private func types(_ log: RunLog) -> some View {
        let kinds = Dictionary(grouping: log.runs.filter { RunKind.names[$0.subtype ?? ""] != nil }) { $0.subtype ?? "" }.sorted { RunLog.km($0.value) > RunLog.km($1.value) }
        if let most = kinds.first.map({ max(RunLog.km($0.value), 0.1) }) {
            AtlasSection("By kind of run") {
                VStack(spacing: 0) {
                    ForEach(kinds, id: \.key) { kind, runs in
                        let km = RunLog.km(runs)
                        AtlasRow(RunKind.names[kind] ?? kind, detail: [TrendWords.count(runs.count, "run", "runs"), TrendWords.distance(km), runs.first?.km.map { "last \(TrendWords.distance($0))" }].compactMap(\.self).joined(separator: ", "),
                                 value: RunLog.pace(runs).map(TrendWords.pace)) {
                            DotPicture.Still(picture: .bar(km / most, .training, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
    }
}

enum RunKind {
    static let names = ["long_run": "Long runs", "easy_run": "Easy runs", "tempo_run": "Tempo runs", "interval_run": "Intervals", "recovery_run": "Recovery runs", "speed_run": "Speed work", "trail_run": "Trail runs", "race_run": "Races"]
}

extension RunLog.Race {
    var title: String {
        switch self {
        case .m400: "400 m"
        case .halfMile: "Half mile"
        case .k1: "1 km"
        case .mile: "1 mile"
        case .miles2: "2 miles"
        case .k5: "5 km"
        case .k10: "10 km"
        case .k15: "15 km"
        case .miles10: "10 miles"
        case .half: "Half marathon"
        case .marathon: "Marathon"
        }
    }
}
