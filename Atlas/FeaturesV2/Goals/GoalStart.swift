import SwiftUI

/// From "I want to sleep more" to the first week: where the body is, how far to go, and an honest answer.
struct GoalStart: View {
    enum First: String, CaseIterable, Identifiable {
        case sleep, weight, run, lift
        var id: Self { self }
        var title: String { switch self { case .sleep: "Sleep longer"; case .weight: "Change your weight"; case .run: "Run faster"; case .lift: "Lift more" } }
        var detail: String { switch self { case .sleep: "A bedtime that moves a little each week"; case .weight: "Slow enough to last, with food targets"; case .run: "Three runs a week for one distance"; case .lift: "Two sessions a week for one exercise" } }
        var symbol: String { switch self { case .sleep: "moon"; case .weight: "scalemass"; case .run: "stopwatch"; case .lift: "dumbbell" } }
        var role: DotRole { switch self { case .sleep: .sleep; case .weight: .energy; case .run: .training; case .lift: .goalStep } }
    }

    let stores: AthleteStores
    let first: First
    /// A target from an older goal, to begin with.
    var suggestion: StandingGoal.Plan?
    var started: (UUID) -> Void = { _ in }
    @State private var kind: GoalPlan.Kind?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let kind {
                    GoalTargetPage(stores: stores, kind: kind, suggested: suggestion?.target) { id in
                        started(id)
                        dismiss()
                    }
                    .id(kind)
                } else {
                    choices
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationTitle(first.title).navigationBarTitleDisplayMode(.inline)
        }
        .tint(AtlasDesign.Ink.primary)
        .onAppear {
            guard kind == nil else { return }
            if let suggestion { kind = suggestion.kind } else if first == .sleep { kind = .sleep } else if first == .weight { kind = .weight }
        }
    }

    @ViewBuilder private var choices: some View {
        if first == .run {
            AtlasPage {
                AtlasSection("Which distance?") {
                    VStack(spacing: 0) {
                        ForEach([1_609.344, 5_000, 10_000, 21_097.5, 42_195], id: \.self) { meters in
                            Button { kind = .run(meters: meters) } label: { AtlasRow(meters == 1_609.344 ? "1 mile" : GoalWords.distance(meters).capitalizedFirst, opens: true) }.buttonStyle(PressStyle())
                        }
                    }
                }
            }
        } else {
            LiftChoice(stores: stores) { kind = .lift(exercise: $0) }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The exercises someone did lately, the most trained first.
private struct LiftChoice: View {
    let stores: AthleteStores
    let choose: (UUID) -> Void
    @State private var search = ""

    private var lifts: [(id: UUID, name: String, sets: Int)] {
        let history = stores.history.current, since = Date.now.addingTimeInterval(-90 * 86_400)
        let counts = Dictionary(grouping: history.sets.lazy.filter { $0.date > since }, by: \.exercise).mapValues(\.count)
        return counts.compactMap { id, count in history.exercises[id].map { (id, $0.name, count) } }.sorted { ($0.2, $1.1) > ($1.2, $0.1) }
            .filter { search.isEmpty || $0.1.localizedStandardContains(search) }
    }

    var body: some View {
        let lifts = lifts
        AtlasPage {
            AtlasSection("Which lift?") {
                if lifts.isEmpty {
                    Text(search.isEmpty ? "Log an exercise in three sessions first. Then Atlas can plan it." : "No lift with this name in the last 90 days.").foregroundStyle(AtlasDesign.Ink.secondary)
                }
                VStack(spacing: 0) {
                    ForEach(lifts.prefix(40), id: \.id) { lift in
                        Button { choose(lift.id) } label: { AtlasRow(lift.name, value: "\(lift.sets) sets", opens: true) }.buttonStyle(PressStyle())
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Find an exercise")
    }
}

/// The slider and what Atlas says about it.
private struct GoalTargetPage: View {
    let stores: AthleteStores
    let kind: GoalPlan.Kind
    var suggested: Double?
    let started: (UUID) -> Void
    /// From 0 to 1 over the range of the slider.
    @State private var place: Double?
    @State private var typedBed = Calendar.current.date(bySettingHour: 23, minute: 30, second: 0, of: .now) ?? .now
    @State private var typedWake = Calendar.current.date(bySettingHour: 7, minute: 0, second: 0, of: .now) ?? .now
    @State private var usesTyped = false
    @State private var height = ""
    @State private var birthYear = ""

    var body: some View {
        let state = stores.goals.baseline(kind)
        switch state {
        case .ready(let base), .stale(let base, _), .estimated(let base, _): content(base)
        case .loading: ProgressView("Reading your last weeks").frame(maxWidth: .infinity, maxHeight: .infinity).atlasRoom()
        case .insufficientData(let days, let required): missing(required - days)
        default: missing(nil)
        }
    }

    // MARK: - Slider

    private func isReversed(_ base: GoalBaseline) -> Bool { if case .run = kind { true } else { false } }

    private func target(_ base: GoalBaseline, _ place: Double) -> Double {
        let share = isReversed(base) ? 1 - place : place, span = base.range.upperBound - base.range.lowerBound
        let raw = base.range.lowerBound + span * share
        return min(max((raw / base.step).rounded() * base.step, base.range.lowerBound), base.range.upperBound)
    }

    private func place(_ base: GoalBaseline, of target: Double) -> Double {
        let span = max(base.range.upperBound - base.range.lowerBound, 0.0001), share = min(max((target - base.range.lowerBound) / span, 0), 1)
        return isReversed(base) ? 1 - share : share
    }

    private var rhythm: Goal.Rhythm? {
        guard usesTyped else { return nil }
        let calendar = Calendar.current
        func minutes(_ date: Date) -> Int { calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date) }
        let bed = minutes(typedBed)
        return .init(bed: bed < 720 ? bed + 1_440 : bed, wake: minutes(typedWake))
    }

    private func content(_ base: GoalBaseline) -> some View {
        let first = place(base, of: suggested ?? base.suggestion ?? base.value), now = place ?? first
        let target = target(base, now), draft = stores.goals.draft(kind, target: target, usual: rhythm), palette = Look.shared.palette
        return AtlasPage(spacing: AtlasDesign.Space.gutter) {
            Text("Now: \(GoalWords.amount(base.value, kind, stores)), from \(basis(base.count)).").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Group {
                if let plan = draft.plan {
                    DotView(picture: .goal(plan, palette: palette).with { dot in if !dot.isBody { dot.hint = 0.8 } else if dot.part > 0 { dot.hint = 1 } })
                } else {
                    DotView(picture: DotPicture.pentagon(size: 6, core: 1, parts: [.init(kind.hues.from, 0)], body: [.init(.breathing, 1)], palette: palette))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 300)
            .accessibilityElement()
            .accessibilityLabel(draft.plan.map { "A plan of \($0.weeks.count) weeks" } ?? "No plan for this target")
            VStack(spacing: 8) {
                Figure(value: GoalWords.amount(target, kind, stores))
                Slider(value: Binding { now } set: { new in
                    if self.target(base, new) != target { HapticPlayer.shared.play(.tick) }
                    place = new
                })
                .tint(AtlasDesign.Ink.primary)
                .accessibilityLabel("Target")
                .accessibilityValue(GoalWords.amount(target, kind, stores))
                .accessibilityIdentifier("goal.slider")
                HStack {
                    Text(GoalWords.amount(self.target(base, 0), kind, stores))
                    Spacer()
                    Text(GoalWords.amount(self.target(base, 1), kind, stores))
                }
                .font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary).monospacedDigit().accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
            AtlasPanel { answer(draft, base) }
            if draft.check.canStart, let plan = draft.plan, let outline = draft.outline {
                AtlasBox("How the plan works") { GoalPlanFacts(stores: stores, plan: plan, outline: outline) }
                GoalWeekBox(stores: stores, plan: plan, outline: outline)
            }
        }
        .sensoryFeedback(.selection, trigger: draft.plan?.weeks.count)
    }

    private func basis(_ count: Int) -> String {
        switch kind {
        case .sleep: "your last \(count) nights"
        case .weight: "\(count) weigh-ins"
        case .run: "\(count) runs in 30 days"
        case .lift: "your last \(count) sessions"
        }
    }

    // MARK: - The answer

    @ViewBuilder private func answer(_ draft: GoalDraft, _ base: GoalBaseline) -> some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            switch draft.check {
            case .realistic(let weeks): words("Realistic, about \(weeks) weeks", first(draft))
            case .stretch(let weeks, let closer):
                words("A stretch, about \(weeks) weeks", first(draft))
                suggestion("Easier: \(GoalWords.amount(closer, kind, stores))", closer, base)
            case .tooFar(let closer):
                words("Too far for one goal", "Take a part of it first. You can go on from there.")
                suggestion("Take \(GoalWords.amount(closer, kind, stores))", closer, base)
            case .refused(let reason): refusal(reason, base)
            case .needsData(let count): words("Atlas needs more to go on", missingWords(count))
            case .needsAnswers(let questions): questionRows(questions)
            }
            if draft.check.canStart {
                if let energy = draft.energy {
                    Text("Starting this sets your food target to \(Words.whole(Double(energy.target))) kcal a day. Atlas estimates that you use about \(Words.whole(Double(energy.burned))).").font(.subheadline)
                }
                Button("Start this goal") {
                    guard stores.goals.start(draft), let id = draft.goal?.id else { return }
                    HapticPlayer.shared.play(.confirm)
                    started(id)
                }
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
                .accessibilityIdentifier("goal.begin")
                Text("A plan for training and habits, not medical advice.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    private func words(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func suggestion(_ title: String, _ value: Double, _ base: GoalBaseline) -> some View {
        Button(title) { withAnimation(.smooth) { place = place(base, of: value) } }.buttonStyle(ChipStyle())
    }

    /// What the first week asks for.
    private func first(_ draft: GoalDraft) -> String {
        guard let plan = draft.plan, let week = plan.weeks.first else { return "" }
        let spare = week.slots.count - week.needed
        let room = spare == 0 ? "" : " Every week has \(spare) \(GoalWords.unit(kind, spare)) to spare."
        return switch kind {
        case .sleep: "Your bedtime moves by \(Goal.bedtimeStep) minutes from week to week." + room
        case .weight: "Atlas follows your trend and moves the food target once a week." + room
        case .run: "\(week.slots.count) runs a week: one fast, one easy, one long." + room
        case .lift: "\(week.slots.count) sessions a week, and the weight grows with you." + room
        }
    }

    @ViewBuilder private func refusal(_ reason: GoalCheck.Refusal, _ base: GoalBaseline) -> some View {
        switch reason {
        case .underHealthyWeight(let limit):
            words("Atlas won’t plan this", "This is below a healthy weight for your height. The lowest target Atlas plans is \(GoalWords.amount(limit, kind, stores)).")
            suggestion("Take \(GoalWords.amount(limit, kind, stores))", limit, base)
        case .under18: words("Atlas won’t plan this", "Atlas plans weight loss for adults only. A doctor can help you with this.")
        case .belowCalorieFloor: words("Atlas won’t plan this", "The food target would be too low to live on. Choose a target closer to your weight now.")
        case .distanceTooLong(let meters): words("This distance is too long for now", "Your longest run can’t grow that far in 16 weeks. \(GoalWords.distance(meters).capitalizedFirst) would work.")
        case .conflicts(let other):
            words("Another goal pulls the other way", (stores.goals.plans.first { $0.id == other }).map { "“\(GoalWords.name($0, stores))” is running. Do this one afterwards." } ?? "Do this one afterwards.")
        case .tooManyGoals: words("Three goals are enough", "Finish or end one of them first.")
        case .alreadyThere: words("You’re there already", "Move the slider to pick a target.")
        }
    }

    @ViewBuilder private func questionRows(_ questions: [GoalCheck.Question]) -> some View {
        words("Atlas has to know this first", questions.contains(.usualTimes) ? "Your device sends hours without times." : "Atlas never plans weight loss without a height and an age.")
        if questions.contains(.usualTimes) {
            DatePicker("Usually in bed", selection: $typedBed, displayedComponents: .hourAndMinute)
            DatePicker("Usually up", selection: $typedWake, displayedComponents: .hourAndMinute)
        }
        if questions.contains(.height) {
            LabeledContent("Height in cm") { TextField("175", text: $height).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
        }
        if questions.contains(.birthYear) {
            LabeledContent("Year of birth") { TextField("2001", text: $birthYear).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
        }
        Button("Continue") {
            if questions.contains(.usualTimes) { usesTyped = true }
            stores.preferences.change { choice in
                if let cm = TypedNumber.value(height), (100...250).contains(cm) { choice.heightCm = cm }
                if let year = Int(birthYear), (1_900...Calendar.current.component(.year, from: .now)).contains(year) { choice.birthYear = year }
            }
        }
        .buttonStyle(AtlasActionStyle(emphasis: .primary))
    }

    // MARK: - Not enough yet

    private func missingWords(_ count: Int) -> String {
        switch kind {
        case .sleep: "\(count) more \(count == 1 ? "night" : "nights") from a watch or band, or typed in, and Atlas knows how you sleep."
        case .weight: "\(count) more \(count == 1 ? "weigh-in" : "weigh-ins") and Atlas knows your trend."
        case .run: "\(count) more \(count == 1 ? "run" : "runs") with a measured distance and Atlas knows your pace."
        case .lift: "\(count) more \(count == 1 ? "session" : "sessions") of this lift and Atlas knows your level."
        }
    }

    private func missing(_ count: Int?) -> some View {
        AtlasPage {
            EmptyPicture(picture: DotPicture.pentagon(size: 6, core: 1, parts: [.init(kind.hues.from, 0)], body: [.init(.breathing, 1)], palette: Look.shared.palette),
                         sentence: count.map { missingWords(max($0, 1)) } ?? "Atlas has nothing to start from yet. Log a few days first.")
            switch kind {
            case .weight: NavigationLink("Log your weight") { IntakeForm(stores: stores, kind: nil) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
            case .sleep: NavigationLink("Type in last night") { NightForm(stores: stores, day: .now) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
            default: EmptyView()
            }
        }
    }
}
