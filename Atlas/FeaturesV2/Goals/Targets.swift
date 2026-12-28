import SwiftUI

/// The words of targets without weeks: how often, how far, how fast.
@MainActor
enum StandingWords {
    static func title(_ goal: StandingGoal, _ stores: AthleteStores) -> String { title(goal.kind, goal.target, stores) }

    static func title(_ kind: StandingGoal.Kind, _ target: Double, _ stores: AthleteStores) -> String {
        switch kind {
        case .sessions(let type): "\(type.displayName) \(Words.whole(target)) \(target == 1 ? "time" : "times") a week"
        case .distance(let length): "Run \(GoalWords.distance(target * 1_000)) a \(length.rawValue)"
        case .runTime: "Run \(Words.minutes(Int(target / 60))) a week"
        case .pace: "Pace of \(GoalWords.pace(target))"
        case .lift(let id, let reps): "\(GoalWords.lift(id, stores)) \(GoalWords.load(target, stores)) × \(reps)"
        }
    }

    static func progress(_ goal: StandingGoal, _ stores: AthleteStores) -> String {
        guard let current = goal.current else { return "Nothing logged yet" }
        return switch goal.kind {
        case .sessions: "\(Words.whole(current)) of \(Words.whole(goal.target)) this week"
        case .distance(let length): "\(GoalWords.distance(current * 1_000)) this \(length.rawValue)"
        case .runTime: "\(Words.minutes(Int(current / 60))) this week"
        case .pace: "\(GoalWords.pace(current)) in the last 28 days"
        case .lift: "Best so far \(GoalWords.load(current, stores))"
        }
    }

    static func role(_ goal: StandingGoal) -> DotRole { switch goal.kind { case .sessions: .training; case .distance, .runTime, .pace: .protein; case .lift: .goalStep } }
}

/// One target: how much is there, and changing or removing it.
struct StandingGoalPage: View {
    let stores: AthleteStores
    let goal: StandingGoal
    @State private var asks = false
    @State private var planning = false
    @Environment(\.dismiss) private var dismiss

    private var now: StandingGoal { stores.standing.goals.first { $0.id == goal.id } ?? goal }

    var body: some View {
        AtlasPage {
            PageLead(picture: .bar(now.fraction ?? 0, StandingWords.role(now), dots: 28, rows: 5, palette: Look.shared.palette), meaning: StandingWords.progress(now, stores),
                     figure: now.fraction.map { $0.formatted(.percent.precision(.fractionLength(0))) }, sentence: StandingWords.progress(now, stores) + ".", tallest: 90)
            if stores.sharing.scope.canEdit {
                TargetField(stores: stores, kind: now.kind, start: now.target) { _ in }
                if let plan = now.plan, !now.isPlanned {
                    AtlasSection("Get there step by step") {
                        Text("Atlas can turn this into a goal with weeks and one step for each day.").font(.subheadline)
                        Button("Plan it") { planning = true }.buttonStyle(ChipStyle())
                    }
                    .sheet(isPresented: $planning) {
                        GoalStart(stores: stores, first: { if case .lift = plan.kind { .lift } else { .run } }(), suggestion: plan)
                    }
                }
                Button("Remove this target", role: .destructive) { asks = true }.foregroundStyle(AtlasDesign.Ink.warning).buttonStyle(WordsStyle())
            }
        }
        .navigationTitle(StandingWords.title(now, stores)).navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this target?", isPresented: $asks, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                Task {
                    await stores.standing.remove(now)
                    if stores.standing.problem == nil { dismiss() }
                }
            }
        }
        if stores.standing.problem != nil { Text("Couldn’t save this change. Try again when you’re online.").font(.footnote).padding() }
    }
}

/// Changes the number of a target.
private struct TargetField: View {
    let stores: AthleteStores
    let kind: StandingGoal.Kind
    let start: Double?
    let saved: (Double) -> Void
    @State private var text = ""
    @State private var seconds = ""
    @State private var isSaved = false

    private var miles: Bool { UserPreferences.shared.distanceUnit == "mi" }

    private var unit: String {
        switch kind {
        case .sessions: "times a week"
        case .distance: miles ? "miles" : "km"
        case .runTime: "minutes a week"
        case .pace: miles ? "min : sec a mile" : "min : sec a km"
        case .lift: stores.strength.unit.rawValue
        }
    }

    private var value: Double? {
        guard let number = TypedNumber.value(text), number > 0 else { return nil }
        return switch kind {
        case .sessions: (1...14).contains(number) ? number.rounded() : nil
        case .distance: miles ? Units.km(miles: number) : number
        case .runTime: number * 60
        case .pace: { let all = number * 60 + (TypedNumber.value(seconds) ?? 0); return miles ? Units.pacePerKm(perMile: all) : all }()
        case .lift: stores.strength.unit.kg(number)
        }
    }

    var body: some View {
        AtlasSection("Target") {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0", text: $text).keyboardType(.decimalPad).font(.title.weight(.light)).frame(maxWidth: 110).accessibilityLabel("Target in \(unit)")
                if case .pace = kind { TextField("00", text: $seconds).keyboardType(.numberPad).font(.title.weight(.light)).frame(maxWidth: 70).accessibilityLabel("Seconds") }
                Text(unit).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                Spacer()
                Button(isSaved ? "Saved" : "Save") {
                    guard let value else { return }
                    stores.standing.set(kind, to: value)
                    HapticPlayer.shared.play(.confirm)
                    isSaved = true
                    saved(value)
                }
                .buttonStyle(ChipStyle(isOn: true)).disabled(value == nil || isSaved)
            }
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
        }
        .onChange(of: text) { _, _ in isSaved = false }
        .onChange(of: seconds) { _, _ in isSaved = false }
        .onAppear {
            guard text.isEmpty, let start else { return }
            switch kind {
            case .sessions: text = Words.whole(start)
            case .distance: text = Words.tenth(miles ? Units.miles(km: start) : start)
            case .runTime: text = Words.whole(start / 60)
            case .pace:
                let all = Int((miles ? Units.pacePerMile(perKm: start) : start).rounded())
                (text, seconds) = ("\(all / 60)", all % 60 < 10 ? "0\(all % 60)" : "\(all % 60)")
            case .lift: text = Words.tenth(stores.strength.unit.from(kg: start))
            }
            Task { isSaved = false }
        }
    }
}

/// Picks what a new target counts.
struct NewTargetPage: View {
    let stores: AthleteStores

    private func isSet(_ kind: StandingGoal.Kind) -> Bool { stores.standing.goals.contains { $0.kind == kind } }

    var body: some View {
        AtlasPage {
            AtlasSection("Workouts a week") {
                VStack(spacing: 0) { ForEach(WorkoutTrackType.allCases.filter { !isSet(.sessions($0)) }) { row($0.displayName, .sessions($0), 2) } }
            }
            AtlasSection("Running") {
                VStack(spacing: 0) {
                    if !isSet(.distance(.week)) { row("Distance a week", .distance(.week), nil) }
                    if !isSet(.distance(.month)) { row("Distance a month", .distance(.month), nil) }
                    if !isSet(.distance(.year)) { row("Distance a year", .distance(.year), nil) }
                    if !isSet(.runTime) { row("Time a week", .runTime, nil) }
                    if !isSet(.pace) { row("Average pace", .pace, nil) }
                }
            }
            Text("Targets for a lift are on the page of the exercise, under Progress.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        .navigationTitle("Add a target").navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, _ kind: StandingGoal.Kind, _ start: Double?) -> some View {
        NavigationLink { NewTarget(stores: stores, title: title, kind: kind, start: start) } label: { AtlasRow(title, opens: true) }.buttonStyle(PressStyle())
    }
}

private struct NewTarget: View {
    let stores: AthleteStores
    let title: String
    let kind: StandingGoal.Kind
    let start: Double?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        AtlasPage { TargetField(stores: stores, kind: kind, start: start) { _ in dismiss() } }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
