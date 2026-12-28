import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// A running workout or climb. The Lock Screen, the banner and the Dynamic Island are made of these pieces, and the tests draw them too.
struct LiveSession {
    typealias State = WorkoutActivityAttributes.ContentState
    let name: String
    let startedAt: Date
    let state: State
    /// The app hasn't said anything for a while, so a timer could be wrong.
    var isStale = false

    var isClimb: Bool { state.activityKind == "climb" }
    var isRun: Bool { state.activityKind == "run" }
    var timer: SessionTimer? { isStale ? nil : state.timer }
    var allowsChanges: Bool { !isClimb }
    var title: String { state.currentExercise.isEmpty ? (isClimb ? "Ready to climb" : "Ready to lift") : state.currentExercise }
    var doneSets: [State.SetRow] { state.currentExerciseSets.filter(\.isDone) }
    var next: String? {
        guard let index = state.exerciseLog.firstIndex(where: { $0.exerciseName == state.currentExercise }), index + 1 < state.exerciseLog.count else { return nil }
        return state.exerciseLog[index + 1].exerciseName
    }

    var lastSet: String? {
        guard let set = doneSets.last else { return nil }
        let weight = GlanceWords.weight(set.weightLb, kilograms: state.usesKilograms == true)
        return set.reps.map { "\(weight), \(GlanceWords.count($0, "rep", "reps"))" } ?? weight
    }

    /// "2 of 4 sets done", for a surface without dots.
    var setsDone: String? { state.currentExerciseSets.isEmpty ? nil : "\(doneSets.count) of \(GlanceWords.count(state.currentExerciseSets.count, "set", "sets")) done" }

    var totals: String {
        isClimb ? "\(GlanceWords.count(state.climbSends, "send", "sends")), \(GlanceWords.count(state.climbAttempts, "attempt", "attempts"))"
            : "\(GlanceWords.count(state.totalSets, "set", "sets")), \(GlanceWords.count(state.totalReps, "rep", "reps"))"
    }
}

/// The Lock Screen and the banner: words on the system's glass, so the wallpaper shows through. The owner wants no color and no dots here.
struct SessionLockScreen: View {
    let session: LiveSession
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    var body: some View {
        LiveSessionLines(session: session)
            .padding(.horizontal, 16).padding(.vertical, 13)
            .foregroundStyle(.primary)
            .environment(\.glance, GlanceStyle(isPlain: true))
            // The banner can't scroll, so the largest text sizes would cut off what matters.
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            // Clear lets the system's glass show. Without a tint the Lock Screen draws a solid card, which is what Reduce Transparency asks for.
            .activityBackgroundTint(isOpaque ? nil : .clear)
    }
}

struct LiveSessionLines: View {
    let session: LiveSession
    @Environment(\.glance) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                GlanceRing(size: 15)
                Text(session.name).font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                if !session.isRun { SessionElapsed(startedAt: session.startedAt).font(.subheadline).foregroundStyle(style.soft) }
            }
            if session.isRun { LiveRun(session: session) } else if session.isClimb, session.timer == nil { LiveClimb(session: session) } else { LiveLift(session: session) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

/// Counts up on its own while the app sleeps.
struct SessionElapsed: View {
    let startedAt: Date
    var body: some View {
        Text(timerInterval: startedAt...startedAt.addingTimeInterval(12 * 3600), countsDown: false)
            .monospacedDigit()
            .multilineTextAlignment(.trailing)
            .frame(maxWidth: 70, alignment: .trailing)
            .accessibilityLabel(Text("Time since the start: \(Text(timerInterval: startedAt...startedAt.addingTimeInterval(12 * 3600), countsDown: false))"))
    }
}

/// A run is only its time. The distance follows at the end.
struct LiveRun: View {
    let session: LiveSession

    var body: some View {
        Text(timerInterval: session.startedAt...session.startedAt.addingTimeInterval(12 * 3600), countsDown: false)
            .font(.largeTitle.weight(.light)).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(Text("Time of this run: \(Text(timerInterval: session.startedAt...session.startedAt.addingTimeInterval(12 * 3600), countsDown: false))"))
    }
}

/// The exercise, its sets as dots, and the rest while one runs.
struct LiveLift: View {
    let session: LiveSession
    @Environment(\.glance) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let timer = session.timer {
                SessionCountdown(timer: timer, allowsChanges: session.allowsChanges)
                SessionProgress(timer: timer)
                HStack {
                    Text(session.title)
                    Spacer(minLength: 8)
                    Text(session.isClimb ? session.totals : session.lastSet ?? session.totals).foregroundStyle(style.soft)
                }
                .font(.subheadline)
            } else {
                HStack(alignment: .firstTextBaseline) {
                    Text(session.title).font(.title3.weight(.medium))
                    Spacer(minLength: 8)
                    if let set = session.lastSet { Text(set).font(.title3.weight(.light).monospacedDigit()).layoutPriority(1) }
                }
                if style.isPlain {
                    if let sets = session.setsDone { Text(sets).font(.subheadline.monospacedDigit()) }
                } else if !session.state.currentExerciseSets.isEmpty {
                    GlanceDots(picture: .sets(done: session.doneSets.count, planned: session.state.currentExerciseSets.count, palette: style.palette))
                        .frame(maxWidth: .infinity, maxHeight: 15, alignment: .leading)
                        .accessibilityElement()
                        .accessibilityLabel("\(session.doneSets.count) of \(GlanceWords.count(session.state.currentExerciseSets.count, "set", "sets")) done")
                }
                HStack {
                    Text(session.next.map { "Next: \($0)" } ?? (session.doneSets.isEmpty ? "No sets logged yet" : session.totals))
                    Spacer(minLength: 8)
                    if session.state.totalSetsPlanned > 0 { Text("\(session.state.setsCompleted) of \(GlanceWords.count(session.state.totalSetsPlanned, "exercise", "exercises"))").monospacedDigit() }
                }
                .font(.caption)
                .foregroundStyle(style.soft)
            }
        }
    }
}

/// Sends, attempts and the last three climbs. A filled mark was sent, a ring is still open.
struct LiveClimb: View {
    let session: LiveSession
    @Environment(\.glance) private var style

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            HStack(spacing: 10) {
                GlanceFigure(label: session.state.climbSends == 1 ? "Send" : "Sends", value: "\(session.state.climbSends)", isLarge: true)
                GlanceFigure(label: session.state.climbAttempts == 1 ? "Attempt" : "Attempts", value: "\(session.state.climbAttempts)", isLarge: true)
                if let top = session.state.climbTop { GlanceFigure(label: "Hardest", value: top, isLarge: true) }
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 4) {
                if session.state.recentClimbs.isEmpty { Text("Log your first climb.").font(.subheadline) }
                ForEach(session.state.recentClimbs.prefix(3)) { LiveClimbLine(climb: $0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct LiveClimbLine: View {
    let climb: LiveSession.State.ClimbRow
    @Environment(\.glance) private var style

    var body: some View {
        HStack(spacing: 6) {
            let hold = style.isPlain ? style.ink : climb.color.map(Self.hold) ?? style.words(.training), isOpen = climb.result == "project"
            Circle().fill(isOpen ? .clear : hold).stroke(isOpen || style.isPlain ? hold : style.soft, lineWidth: isOpen ? 2 : 0.5).frame(width: 9, height: 9)
            Text([climb.grade, climb.color?.lowercased()].compactMap(\.self).joined(separator: ", "))
            Spacer(minLength: 4)
            Text("\(climb.resultLabel), \(climb.attempts)").foregroundStyle(style.soft).accessibilityLabel("\(climb.resultLabel), \(GlanceWords.count(climb.attempts, "attempt", "attempts"))")
        }
        .font(.caption)
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }

    /// The color of the holds in the gym. Its name always stands beside it.
    static func hold(_ name: String) -> Color {
        switch name {
        case "White": .white
        case "Yellow": .yellow
        case "Orange": .orange
        case "Green": .green
        case "Blue": .blue
        case "Red": .red
        case "Purple": .purple
        case "Brown": .brown
        case "Black": .black
        case "Pink": .pink
        default: .gray
        }
    }
}

/// How much of the rest or hang is over. The system moves it.
struct SessionProgress: View {
    let timer: SessionTimer
    @Environment(\.glance) private var style

    var body: some View {
        Group {
            if let paused = timer.paused {
                ProgressView(value: 1 - min(Double(paused) / max(timer.endsAt.timeIntervalSince(timer.startedAt), 1), 1))
            } else {
                ProgressView(timerInterval: timer.interval, countsDown: timer.kind == .rest) { EmptyView() } currentValueLabel: { EmptyView() }
            }
        }
        .progressViewStyle(.linear)
        .tint(style.isPlain || style.isOnBlack ? style.words(.training) : style.palette.tone(.training, 0.4).color)
        .accessibilityHidden(true)
    }
}

/// The rest or hang with its buttons.
struct SessionCountdown: View {
    let timer: SessionTimer
    var compact = false
    var allowsChanges = false
    @Environment(\.glance) private var style

    private var label: String {
        switch timer.kind {
        case .prepare: "Get ready"
        case .work: "Hang"
        case .rest: "Rest"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            if compact { time } else {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 5) {
                        if timer.paused != nil { Image(systemName: "pause.fill").font(.caption).accessibilityLabel("Paused") }
                        time.font(.title.weight(.light)).frame(minWidth: 66, alignment: .leading)
                    }
                    Text(timer.set.flatMap { set in timer.sets.map { "\(label), set \(set) of \($0)" } } ?? label).font(.caption).foregroundStyle(style.soft)
                }
                Spacer(minLength: 0)
                if allowsChanges, timer.kind == .rest, timer.set == nil { buttons }
            }
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.72)
    }

    private var time: some View {
        Group {
            if let paused = timer.paused {
                Text("\(paused) s")
            } else {
                Text(timerInterval: timer.interval, countsDown: true, showsHours: false)
                    .accessibilityLabel(Text("\(label) \(Text(timerInterval: timer.interval, countsDown: true))"))
            }
        }
        .frame(maxWidth: compact ? 48 : nil, alignment: compact ? .trailing : .leading)
    }

    private var buttons: some View {
        HStack(spacing: 6) {
            Button(intent: ChangeRestIntent(seconds: -15)) { Text(verbatim: "\u{2212}15") }.accessibilityLabel("Shorten rest by 15 seconds")
            Button(intent: ChangeRestIntent(seconds: 15)) { Text(verbatim: "+15") }.accessibilityLabel("Extend rest by 15 seconds")
            Button(intent: ChangeRestIntent(seconds: nil)) { Text("Skip") }.accessibilityLabel("Skip rest")
        }
        .buttonStyle(SessionButton())
    }
}

private struct SessionButton: ButtonStyle {
    @Environment(\.glance) private var style
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 12)
            .frame(minWidth: 46, minHeight: 40)
            .background(style.isPlain ? Color.primary.opacity(0.14) : style.button, in: .capsule)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

// The three small places of the Dynamic Island.

struct IslandLeading: View {
    let session: LiveSession
    @Environment(\.glance) private var style
    var body: some View {
        if let timer = session.timer {
            Image(systemName: timer.kind == .work ? "figure.climbing" : "timer").foregroundStyle(style.words(.training)).accessibilityLabel(timer.kind == .work ? "Hang" : "Rest")
        } else { GlanceRing(size: 15).padding(.horizontal, 3) }
    }
}

struct IslandTrailing: View {
    let session: LiveSession
    var body: some View {
        Group {
            if let timer = session.timer {
                SessionCountdown(timer: timer, compact: true)
            } else if session.isRun {
                SessionElapsed(startedAt: session.startedAt)
            } else if session.isClimb {
                Text("\(session.state.climbSends) of \(session.state.climbAttempts)").accessibilityLabel(session.totals)
            } else {
                Text(GlanceWords.count(session.state.totalSets, "set", "sets"))
            }
        }
        .font(.caption.weight(.semibold))
        .monospacedDigit()
    }
}

struct IslandMinimal: View {
    let session: LiveSession
    @Environment(\.glance) private var style
    var body: some View {
        if let timer = session.timer {
            if timer.paused != nil { Image(systemName: "pause.fill").accessibilityLabel("Paused") } else {
                ProgressView(timerInterval: timer.interval, countsDown: timer.kind != .work) { EmptyView() } currentValueLabel: { EmptyView() }
                    .progressViewStyle(.circular)
                    .tint(style.words(.training))
            }
        } else { GlanceRing(size: 14) }
    }
}
