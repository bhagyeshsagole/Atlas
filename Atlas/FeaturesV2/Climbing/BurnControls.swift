import SwiftUI

struct ClimbFields: Codable {
    var outcome: ClimbOutcome
    var place: ClimbPlace?
    var mode: ClimbMode?
    var project: UUID?
    var highPoint: Int?
    var scale: GradeScale?
    var grade: String?

    func write(_ attempt: ClimbAttempt, workout: UUID, account: UUID) -> Tables.ClimbWrite {
        Tables.ClimbWrite(id: attempt.id, workoutId: workout, userId: account,
                          gradeSystem: scale?.rawValue ?? attempt.gradeSystem.rawValue, grade: grade ?? attempt.grade,
                          attempts: attempt.attempts, result: attempt.result.rawValue, loggedAt: attempt.loggedAt,
                          climbMode: mode?.rawValue, place: place?.rawValue, outcome: outcome.rawValue,
                          projectId: project, highPoint: highPoint)
    }
}

struct BurnControls: View {
    let stores: AthleteStores
    let logger: ClimbingLoggerService
    let grade: String
    let color: String?
    @Binding var fields: [UUID: ClimbFields]
    let changed: () -> Void
    @State private var project: UUID?
    @State private var location: ClimbPlace?
    @State private var mode: ClimbMode?
    @State private var highPoint: Double?
    @State private var showing = false
    @State private var firstTry = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var store: ClimbingStore { stores.climbing }
    private var selected: ClimbProject? { store.projects.first { $0.project.id == project }?.project }
    private var current: String { selected?.name ?? grade }
    private var attempts: Int {
        logger.climbs.reversed().prefix { climb in
            climb.result == .project && fields[climb.id]?.project == project &&
            (project != nil || (climb.rawGrade == grade && climb.routeColor == color && climb.gradeSystem == logger.gradeSystem))
        }.reduce(0) { $0 + $1.attempts }
    }

    var body: some View {
        AtlasPanel(floats: true) {
            VStack(alignment: .leading, spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    HStack { details }
                    VStack(alignment: .leading, spacing: 0) { details }
                }
                if let last = store.burns.burns.last, last.date >= logger.startedAt, let length = store.burns.suggestedRest {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let elapsed = store.burns.rest(at: context.date) ?? 0, left = max(0, length - elapsed)
                        VStack(alignment: .leading, spacing: 6) {
                            DotView(picture: .bar(Double(left) / Double(max(length, 1)), .training, dots: 30, rows: 2, palette: Look.shared.palette)).frame(maxWidth: .infinity).accessibilityHidden(true)
                            Text("Last try \(stamp(elapsed)) ago, " + (left > 0 ? "rest \(stamp(left)) more" : "rested")).font(.footnote.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                    }
                }
                HStack(spacing: 12) {
                    Button("Try") { record(.attempt) }.buttonStyle(AtlasActionStyle(emphasis: .secondary))
                    Button("Sent") { record(.send) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
                        .simultaneousGesture(DragGesture(minimumDistance: 14).onEnded { value in if value.translation.height < -32 { firstTry = true } })
                        .accessibilityAction(named: "First try options") { firstTry = true }
                        .contextMenu { firstTryActions }
                }
            }
        }
        .background(ClimbShake { undo() })
        .sheet(isPresented: $showing) { options }
        .confirmationDialog("First try", isPresented: $firstTry, titleVisibility: .visible) { firstTryActions }
        .onChange(of: logger.gradeSystem) { _, _ in project = nil; mode = nil }
        .onChange(of: grade) { _, _ in project = nil; highPoint = nil }
    }

    @ViewBuilder private var details: some View {
        Button { showing = true } label: {
            Label(current, systemImage: "slider.horizontal.3").lineLimit(2).frame(minHeight: 44)
        }.buttonStyle(PressStyle()).accessibilityHint("Select a project, location and high point")
        Spacer(minLength: 8)
        Text(attempts == 1 ? "1 try" : "\(attempts) tries").monospacedDigit().foregroundStyle(AtlasDesign.Ink.secondary)
            .contentTransition(.numericText())
            .animation(reduced ? nil : .easeOut(duration: 0.18), value: attempts)
        if let last = logger.climbs.last, fields[last.id] != nil {
            Button("Undo", systemImage: "arrow.uturn.backward", action: undo).buttonStyle(WordsStyle())
        }
    }
    @ViewBuilder private var firstTryActions: some View {
        Button("Flash, you knew how others did it") { record(.flash) }
        Button("Onsight, you knew nothing about it") { record(.onsight) }
    }
    private var options: some View {
        NavigationStack {
            AtlasForm {
                Picker("Project", selection: $project) {
                    Text("No project").tag(nil as UUID?)
                    ForEach(store.projects.filter { !$0.project.archived }, id: \.project.id) { entry in
                        Text("\(entry.project.name), \(entry.project.grade)").tag(Optional(entry.project.id))
                    }
                }.onChange(of: project) { _, _ in mode = nil; highPoint = nil }
                if let selected { Text("\(selected.grade), \(selected.place.rawValue)") }
                else {
                    Picker("Place", selection: $location) {
                        Text("Unspecified").tag(nil as ClimbPlace?)
                        Text("Gym").tag(Optional(ClimbPlace.indoor))
                        Text("Rock").tag(Optional(ClimbPlace.outdoor))
                    }
                }
                Picker("Climbing style", selection: $mode) {
                    Text("Unspecified").tag(nil as ClimbMode?)
                    ForEach(ClimbMode.allCases, id: \.self) { item in Text(item.rawValue.athleteTitle).tag(Optional(item)) }
                }
                Toggle("Record high point", isOn: Binding(get: { highPoint != nil }, set: { highPoint = $0 ? 0 : nil }))
                if let highPoint {
                    Text("\(Int(highPoint))% of the climb")
                    Slider(value: Binding(get: { self.highPoint ?? 0 }, set: { self.highPoint = $0 }), in: 0...99, step: 1)
                        .accessibilityLabel("High point")
                }
                Text("For a first try, swipe up on Sent to choose flash or onsight.").font(.footnote)
            }
            .navigationTitle("Current climb").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
        }.tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) }
    }

    private func undo() {
        guard !logger.isSaving, let last = logger.climbs.last, fields[last.id] != nil else { return }
        logger.deleteClimb(id: last.id)
        fields[last.id] = nil
        store.undo()
        HapticPlayer.shared.play(.tick)
        changed()
    }

    private func stamp(_ seconds: Int) -> String { String(format: "%d:%02d", seconds / 60, seconds % 60) }

    private func record(_ outcome: ClimbOutcome) {
        guard !firstTry || outcome != .send, !logger.isSaving else { return }
        let result: ClimbResult = outcome == .attempt ? .project : outcome == .send ? .send : .flash
        let old = logger.gradeSystem
        if let selected {
            logger.gradeSystem = ClimbingGradeSystem(rawValue: selected.scale.rawValue) ?? .yds
        }
        let recordedGrade = selected.map { project in
            project.scale == .french || project.scale == .ewbank ?
                project.scale.convert(project.grade, to: .yds).first ?? project.grade : project.grade
        } ?? grade
        logger.logClimb(grade: recordedGrade, color: selected == nil ? color : nil, attempts: 1, result: result)
        logger.gradeSystem = old
        guard let last = logger.climbs.last else { return }
        fields[last.id] = ClimbFields(outcome: outcome, place: selected?.place ?? location, mode: mode,
                                      project: selected?.id, highPoint: outcome.isSend ? 100 : highPoint.map(Int.init),
                                      scale: selected?.scale, grade: selected?.grade)
        store.log(outcome, project: selected?.id)
        highPoint = nil
        HapticPlayer.shared.play(outcome.isSend ? (selected == nil ? .success : .achievement) : .tick)
        changed()
    }
}

private struct ClimbShake: UIViewRepresentable {
    let undo: () -> Void
    final class Receiver: UIView {
        var handle: (() -> Void)?
        override var canBecomeFirstResponder: Bool { true }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { becomeFirstResponder() }
        }
        override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
            if motion == .motionShake { handle?() }
            else { super.motionEnded(motion, with: event) }
        }
    }
    func makeUIView(context: Context) -> Receiver {
        let view = Receiver()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: Receiver, context: Context) { view.handle = undo }
}
