import SwiftUI

/// The five running goals with where each stands. Tapping one changes it.
struct RunGoalRows: View {
    let vm: ProgressViewModel
    let userId: UUID?
    @State private var editing: RunGoalType?

    var body: some View {
        let log = vm.runLog
        VStack(spacing: 0) {
            ForEach(RunGoalType.allCases) { type in
                let goal = vm.runningGoals[type], progress = goal.flatMap { log.progress(toward: $0) }
                Button { editing = type } label: {
                    AtlasRow(type.title, detail: progress.map { detail(type, $0) } ?? (goal == nil ? nil : type == .pace ? "No runs in the last 28 days" : nil), value: goal.flatMap { type.words($0) } ?? "Set", opens: true) {
                        DotPicture.Still(picture: .bar(progress?.fraction ?? 0, .goalStep, dots: 10, rows: 2, palette: Look.shared.palette), use: DisplayUse.now(false)).frame(width: 74).accessibilityHidden(true)
                    }
                }
                .buttonStyle(PressStyle()).disabled(userId == nil)
            }
        }
        .sheet(item: $editing) { type in
            if let userId { RunGoalEditSheet(vm: vm, userId: userId, goalType: type).presentationDetents([.medium]).presentationBackground { AtlasRoom(isCalm: true) } }
        }
    }

    private func detail(_ type: RunGoalType, _ progress: RunLog.Progress) -> String {
        if progress.isMet { return "Reached" }
        return switch type {
        case .distance: "\(TrendWords.distance(progress.current)) this week"
        case .monthlyDistance: "\(TrendWords.distance(progress.current)) this month"
        case .yearlyDistance: "\(TrendWords.distance(progress.current)) this year"
        case .duration: "\(Words.minutes(Int(progress.current / 60))) this week"
        case .pace: "\(TrendWords.pace(Int(progress.current))) over the last 28 days"
        }
    }
}

extension RunGoalType {
    var title: String {
        switch self {
        case .distance: "Distance each week"
        case .monthlyDistance: "Distance each month"
        case .yearlyDistance: "Distance this year"
        case .duration: "Time each week"
        case .pace: "Average pace"
        }
    }

    @MainActor func words(_ goal: RunGoal) -> String? {
        switch self {
        case .distance, .monthlyDistance, .yearlyDistance: goal.targetDistanceKm.map(TrendWords.distance)
        case .duration: goal.targetDurationSeconds.map { Words.minutes($0 / 60) }
        case .pace: goal.targetPaceSecPerKm.map(TrendWords.pace)
        }
    }
}

/// All running goals on their own page.
struct RunGoalsHubSheet: View {
    let vm: ProgressViewModel
    let userId: UUID?

    var body: some View {
        let log = vm.runLog, set = RunGoalType.allCases.compactMap { vm.runningGoals[$0] }, met = set.filter { log.progress(toward: $0)?.isMet ?? false }.count
        AtlasPage {
            PageLead(picture: .columns(RunGoalType.allCases.map { type in
                DotPicture.Column(vm.runningGoals[type].flatMap { log.progress(toward: $0)?.fraction }, .goalStep, usual: vm.runningGoals[type] == nil ? nil : 0...1)
            }, rows: 10, thick: 4, gap: 2, palette: Look.shared.palette), meaning: "\(met) of \(set.count) goals reached", figure: set.isEmpty ? nil : "\(met) of \(set.count)", note: "reached",
                     sentence: set.isEmpty ? "Pick a distance, a time or a pace to run toward." : met == set.count ? "Every running goal is reached." : "Each column fills as you run.")
            RunGoalRows(vm: vm, userId: userId)
        }
        .navigationTitle("Run goals").navigationBarTitleDisplayMode(.inline)
    }
}

struct RunGoalEditSheet: View {
    let vm: ProgressViewModel
    let userId: UUID
    let goalType: RunGoalType
    @State private var text = ""
    @State private var original = ""
    @State private var problem: String?
    @State private var isSaving = false
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    private var unit: String { UserPreferences.shared.distanceUnit }
    private var isPace: Bool { goalType == .pace }
    private var isDistance: Bool { [.distance, .monthlyDistance, .yearlyDistance].contains(goalType) }

    var body: some View {
        NavigationStack {
            AtlasPage {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    Text(question).font(.title3)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        TextField(isPace ? "mm:ss" : "0", text: $text).keyboardType(isPace ? .numbersAndPunctuation : .decimalPad).focused($isTyping)
                            .font(.largeTitle.weight(.light).monospacedDigit()).fixedSize().accessibilityLabel(goalType.title)
                        Text(isPace ? "per \(unit)" : isDistance ? unit : "minutes").foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                    Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 1)
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.subheadline) }
                }
                Button("Save goal") { Task { await save() } }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isSaving)).disabled(isSaving || text.isEmpty)
            }
            .navigationTitle(goalType.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .tint(AtlasDesign.Ink.primary)
        .onChange(of: text) { problem = nil }
        .task {
            let goal = vm.runningGoals[goalType]
            func plain(_ value: Double) -> String { value.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) }
            if isDistance { text = goal?.targetDistanceKm.map { plain(unit == "mi" ? $0 / 1.609344 : $0) } ?? "" }
            else if isPace { text = goal?.targetPaceSecPerKm.map { RunGoalInput.pace($0, unit: unit) } ?? "" }
            else { text = goal?.targetDurationSeconds.map { plain(Double($0) / 60) } ?? "" }
            original = text
            isTyping = true
        }
    }

    private var question: String {
        switch goalType {
        case .distance: "How far do you want to run each week?"
        case .monthlyDistance: "How far do you want to run each month?"
        case .yearlyDistance: "How far do you want to run this year?"
        case .duration: "How long do you want to run each week?"
        case .pace: "What average pace do you want to reach?"
        }
    }

    private func save() async {
        guard !isSaving else { return }
        if original == text && !original.isEmpty { dismiss(); return }
        let km = isDistance ? RunGoalInput.distanceKm(text, unit: unit) : nil
        let duration = goalType == .duration ? RunGoalInput.seconds(minutes: text) : nil
        let pace = isPace ? RunGoalInput.paceSecPerKm(text, unit: unit) : nil
        guard km != nil || duration != nil || pace != nil else {
            problem = isPace ? "Use minutes and two digits for seconds." : isDistance ? "Enter a distance above zero." : "Enter at least one minute."
            return
        }
        isSaving = true
        defer { isSaving = false }
        guard await vm.saveRunGoal(type: goalType, userId: userId, targetDistanceKm: km, targetDurationSeconds: duration, targetPaceSecPerKm: pace, paceBasis: nil, paceBasisValue: nil) else {
            problem = "Couldn’t save your goal. Check your connection and try again."
            return
        }
        HapticPlayer.shared.play(.confirm)
        dismiss()
    }
}
