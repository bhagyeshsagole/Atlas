import SwiftUI

/// A run while Atlas keeps the time. Every dot is a minute.
/// Atlas doesn't record the way, so the person types the distance at the end or leaves it to the watch.
struct RunSession: View {
    let logger: WorkoutLoggerService
    let stores: AthleteStores
    private let goal: GoalPlan?
    let onFinished: () -> Void

    /// `goal` is for previews. The app looks for the running goal itself.
    init(logger: WorkoutLoggerService, stores: AthleteStores, goal: GoalPlan? = nil, end: Date? = nil, onFinished: @escaping () -> Void) {
        (self.logger, self.stores, self.goal, self.onFinished) = (logger, stores, goal, onFinished)
        _end = State(initialValue: end)
    }

    @Environment(WorkoutSessionManager.self) private var sessions
    @Environment(\.dynamicTypeSize) private var size
    /// When the run stopped. Then the page asks for the distance.
    @State private var end: Date?
    @State private var distance = ""
    @State private var saved: WorkoutLoggerService.Finished?
    @State private var failed = false
    @State private var asksDiscard = false
    @State private var milestone: Milestone?
    @State private var asking: AfterSession?

    private var miles: Bool { UserPreferences.shared.distanceUnit == "mi" }
    private var seconds: Int { max(0, Int((end ?? .now).timeIntervalSince(logger.startedAt))) }
    private var meters: Double? {
        TypedNumber.value(distance).flatMap { $0 > 0 && $0 < 500 ? (miles ? Units.km(miles: $0) : $0) * 1_000 : nil }
    }
    private var isTooFast: Bool { meters.map { Discipline.running.isTooFast($0, in: seconds) } ?? false }
    private var pace: String? { isTooFast ? nil : meters.map { GoalWords.pace(Double(seconds) / ($0 / 1_000)) } }
    private var isValid: Bool { distance.trimmed.isEmpty || (meters != nil && !isTooFast) }

    /// The run that a goal asks for today.
    private var step: (plan: GoalPlan, step: GoalStep)? {
        for plan in goal.map({ [$0] }) ?? stores.goals.plans {
            guard case .run = plan.kind, plan.state == .active, let step = plan.todayStep, !step.isDone, step.reason != .rest else { continue }
            return (plan, step)
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            AtlasPage {
                if saved != nil { summary } else if end != nil { result } else { running }
                // Large buttons over the page would cover the field for the distance.
                if size.isAccessibilitySize { action }
            }
            .safeAreaBar(edge: .bottom) {
                if !size.isAccessibilitySize { action.frame(maxWidth: AtlasDesign.Layout.formWidth).padding(.horizontal, AtlasDesign.Space.gutter).padding(.vertical, AtlasDesign.Space.tight) }
            }
            .navigationTitle(logger.sessionName).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if saved == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Menu {
                            Button("Keep it running", systemImage: "rectangle.portrait.and.arrow.forward") { sessions.minimise() }
                            Button("Discard run", systemImage: "trash", role: .destructive) { asksDiscard = true }
                        } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Leave the run").accessibilityHint("Keeps it running or discards it")
                    }
                }
            }
            .alert("Discard this run?", isPresented: $asksDiscard) {
                Button("Discard", role: .destructive, action: onFinished)
                Button("Keep running", role: .cancel) {}
            } message: { Text("Its time won’t be saved.") }
        }
        .tint(AtlasDesign.Ink.primary)
        .interactiveDismissDisabled()
        .milestoneCelebration($milestone)
        .sheet(item: $asking, onDismiss: onFinished) { AfterWorkoutSheet(store: stores.sessions, session: $0) }
    }

    // MARK: - Three steps: running, the distance, what it was

    @ViewBuilder private var running: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            TimelineView(.periodic(from: logger.startedAt, by: 60)) { context in
                DotView(picture: .minutes(max(0, Int(context.date.timeIntervalSince(logger.startedAt)) / 60), palette: Look.shared.palette), lightsUp: true)
                    .frame(maxWidth: .infinity, maxHeight: 170)
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                RunClock(start: logger.startedAt)
                Text("Every dot is a minute. The time keeps running while your phone is locked.").font(.title3).fixedSize(horizontal: false, vertical: true)
            }
        }
        if let step {
            AtlasSection("Today’s step") {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    Text(GoalWords.headline(step.step, plan: step.plan, stores: stores)).font(.title3)
                    Text(GoalWords.reason(step.step, plan: step.plan, stores: stores)).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                    StepPictureView(stores: stores, plan: step.plan, step: step.step)
                }
            }
        }
    }

    @ViewBuilder private var result: some View {
        PageLead(picture: .minutes(seconds / 60, palette: Look.shared.palette), meaning: "\(seconds / 60) minutes of running", figure: Units.clock(Double(seconds)),
                 sentence: isTooFast ? "Nobody runs that fast. Check the distance." : pace.map { "\($0)." } ?? "Type the distance from your watch, the treadmill or the track. It can stay empty.")
        AtlasSection("Distance") {
            HStack(alignment: .firstTextBaseline) {
                TextField("0", text: $distance).font(AtlasDesign.TypeStyle.metric).keyboardType(.decimalPad).accessibilityLabel("Distance in \(miles ? "miles" : "kilometers")").accessibilityIdentifier("run.distance")
                Text(miles ? "mi" : "km").foregroundStyle(AtlasDesign.Ink.secondary)
            }
            .frame(minHeight: AtlasDesign.Layout.hit)
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
            if !isValid, !isTooFast { Text("Enter a distance above 0 and under 500 \(miles ? "mi" : "km").").font(.footnote) }
            if failed { Text("Couldn’t save the run. Your entry is still here.").font(.footnote) }
        }
    }

    @ViewBuilder private var summary: some View {
        PageLead(picture: .minutes(seconds / 60, palette: Look.shared.palette), meaning: "\(seconds / 60) minutes of running",
                 figure: meters.map { GoalWords.length($0) } ?? Words.minutes(max(seconds / 60, 1)), note: meters == nil ? nil : "in \(Units.clock(Double(seconds)))",
                 sentence: pace.map { "\($0)." } ?? "Saved to your log.")
        if let saved { SessionHighlights(stores: stores, workout: saved.id, celebrate: milestone == nil) }
    }

    @ViewBuilder private var action: some View {
        if let saved {
            Button("Done") {
                if let questions = stores.sessions.questions(after: saved.id, title: logger.sessionName) { asking = questions } else { onFinished() }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary))
        } else if end != nil {
            VStack(spacing: AtlasDesign.Space.tight) {
                Button("Save the run", action: save).buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(!isValid).accessibilityIdentifier("run.save")
                Button("Keep running") { withAnimation(.smooth(duration: 0.25)) { end = nil } }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
            }
        } else {
            Button("Finish the run") {
                HapticPlayer.shared.play(.tick)
                withAnimation(.smooth(duration: 0.25)) { end = .now }
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary)).accessibilityIdentifier("run.finish")
        }
    }

    private func save() {
        guard let end, isValid else { return }
        do {
            let result = try logger.finishRun(at: end, meters: meters, in: stores)
            (saved, failed) = (result, false)
            milestone = result.milestone
            HapticPlayer.shared.play(.success)
        } catch { failed = true }
    }
}

/// The large clock of a running session. The system counts, so nothing else on the page is drawn again.
private struct RunClock: View {
    let start: Date
    @ScaledMetric(relativeTo: .largeTitle) private var size = 64.0

    var body: some View {
        Text(start, style: .timer).font(.system(size: size, weight: .light)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.4)
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(Text("Time of this run: \(Text(start, style: .timer))"))
    }
}
