import SwiftUI

/// Pick a time and a question, and get an answer from the person's own numbers.
struct DetailAnalyzeSheet: View {
    let vm: ProgressViewModel
    let userId: UUID?
    let topic: TrainingAnalysis.Topic
    @State private var scope = TrainingAnalysis.Scope.month
    @State private var asked: String?
    @State private var isWorking = false
    @State private var answer: String?
    @State private var points: [(name: String, value: Double)] = []
    @State private var chosen: Int?
    @State private var issue: String?
    @State private var noData = false
    @State private var failedQuestion: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            AtlasPage {
                if let answer { result(answer) } else if isWorking { working } else { questions }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if answer == nil { Button("Close") { dismiss() } } else { Button("Back") { (answer, issue, points, chosen) = (nil, nil, [], nil) } }
                }
            }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationDetents([.large]).presentationBackground { AtlasRoom(isCalm: true) }
    }

    private var title: String {
        switch topic {
        case .lifting: "About your lifting"
        case .running: "About your running"
        case .nutrition: "About your food"
        case .recovery: "About your recovery"
        }
    }

    private var role: DotRole {
        switch topic {
        case .lifting, .running: .training
        case .nutrition: .energy
        case .recovery: .hrv
        }
    }

    private var ideas: [String] {
        switch topic {
        case .lifting: ["Which lifts stalled, and why?", "How much work does each muscle get?", "What could my next records be?", "What should I change in my program?"]
        case .running: ["Is my pace getting better?", "How is my distance growing?", "Am I running too hard on easy days?", "Am I ready for a race?"]
        case .nutrition: ["Do I reach my protein goal?", "Do my meals fit my workouts?", "How steady is my energy?", "What should I eat more or less of?"]
        case .recovery: ["Am I training too much?", "How does sleep change my training?", "What does my HRV show?", "Do rest and training balance?"]
        }
    }

    private func words(_ scope: TrainingAnalysis.Scope) -> String {
        switch scope {
        case .week: "7 days"
        case .month: "30 days"
        case .overall: "12 months"
        }
    }

    @ViewBuilder private var questions: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Text("Which time should the answer cover?").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            Picker("Time", selection: $scope) { ForEach([TrainingAnalysis.Scope.week, .month, .overall], id: \.self) { Text(words($0)).tag($0) } }.pickerStyle(.segmented)
        }
        if topic == .recovery, let userId { HealthAnalysisControl(account: userId) }
        if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.subheadline) }
        if noData { Button(topic == .nutrition ? "Log a meal" : topic == .recovery ? "Connect Apple Health" : "Log a workout") { fill() }.buttonStyle(AtlasActionStyle(emphasis: .primary)) }
        if let failedQuestion { LoadRetry("Couldn’t get an answer.") { await ask(failedQuestion) } }
        VStack(spacing: 0) {
            ForEach(ideas, id: \.self) { idea in Button { Task { await ask(idea) } } label: { AtlasRow(idea, opens: true) } }
        }
        .buttonStyle(PressStyle())
        Text("Atlas sends the numbers for this question to Claude, made by Anthropic, and shows what comes back. It can be wrong.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
    }

    private var working: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            DotView(picture: DotPicture.chart((0..<12).map { DotChart.Bar(Double($0 % 5 + 3), name: "", text: "") }, role: role, palette: Look.shared.palette).unlit).frame(maxWidth: .infinity, maxHeight: 150).accessibilityHidden(true)
            HStack(spacing: 10) { ProgressView(); Text("Reading your numbers").font(.title3) }
            if let asked { Text(asked).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
    }

    @ViewBuilder private func result(_ text: String) -> some View {
        if let asked { Text(asked).font(.title2) }
        if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.subheadline) }
        if !points.isEmpty { DotChart(bars: points.map { DotChart.Bar($0.value, name: $0.name, text: $0.value.formatted(.number.precision(.fractionLength(0...1)))) }, role: role, name: "The numbers behind the answer", tallest: 150, chosen: $chosen) }
        Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)).font(.body).lineSpacing(3).textSelection(.enabled)
        Text("Written by Claude from your saved numbers. Check it before you act on it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
    }

    private func fill() {
        if topic == .recovery {
            Task {
                do {
                    try await HealthKitService.shared.requestAuthorization()
                    (noData, issue) = (false, nil)
                } catch { issue = "Couldn’t open Apple Health. Try again." }
            }
        } else {
            dismiss()
            AppDeepLinkRouter.shared.pendingAction = topic == .nutrition ? .logMeal : .startWorkout(type: topic == .lifting ? "lift" : "run")
        }
    }

    private func ask(_ question: String) async {
        guard !isWorking else { return }
        guard let userId else { issue = "Sign in again to ask about your training."; return }
        guard topic != .recovery || AIHealthConsent.isGiven(by: userId) else { issue = "Allow health data above before asking about recovery."; return }
        (isWorking, asked, issue, failedQuestion, noData, points) = (true, question, nil, nil, false, [])
        defer { isWorking = false }
        let analysis = TrainingAnalysis(progress: vm, account: userId)
        do {
            if topic == .running || topic == .lifting {
                if vm.loadFailed { await vm.load(userId: userId) }
                guard !vm.loadFailed else { failedQuestion = question; return }
            }
            answer = try await analysis.answer(question, about: topic, in: scope)
            points = try await analysis.chart(for: topic).compactMap { point in point.value.map { (point.start.formatted(.dateTime.month(.abbreviated).day()), $0) } }
        } catch is TrainingAnalysis.NoData {
            issue = topic == .recovery ? "No readings are available for this period." : "Nothing was logged for this period."
            noData = true
        } catch is TrainingAnalysis.HealthNotAllowed {
            issue = "Allow health data above before asking about recovery."
        } catch {
            guard !error.isCancellation else { return }
            if answer != nil { issue = "Couldn’t load the chart." } else { failedQuestion = question }
        }
    }
}
