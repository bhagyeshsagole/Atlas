import SwiftUI

/// One goal: how far it is, what to do today, and how the body answered so far.
struct GoalPage: View {
    let stores: AthleteStores
    let plan: GoalPlan
    /// Other goals that are running, to switch between them in the panel.
    var others: [GoalPlan] = []
    var choose: (UUID) -> Void = { _ in }
    @State private var week: Int?
    @State private var wave = 0

    private var chosen: GoalWeek? { week.flatMap { number in plan.weeks.first { $0.number == number } } }

    var body: some View {
        let palette = Look.shared.palette
        VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
            VStack(spacing: AtlasDesign.Space.inset) {
                pentagon(palette)
                VStack(spacing: 4) {
                    if let chosen { Text("Week \(chosen.number)").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
                    Text(week == 0 ? "Where you started: \(GoalWords.amount(plan.start, plan.kind, stores))." : chosen.map { GoalWords.week($0, plan, stores) } ?? GoalWords.sentence(plan, stores))
                        .font(.title3).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
            if let news = stores.goals.news.first(where: { $0.goal == plan.id && $0.kind != .finished(isReached: true) }) { NewsRow(stores: stores, plan: plan, news: news) }
            if plan.state == .active, plan.todayStep != nil {
                StepPanel(stores: stores, plan: plan, others: others, choose: choose)
            } else if case .paused = plan.state {
                Button("Continue this goal") {
                    stores.goals.resume(plan.id)
                    HapticPlayer.shared.play(.confirm)
                }
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
            }
            proof(palette)
        }
        .task(id: stores.goals.news.first?.id) {
            guard let news = stores.goals.news.first, news.goal == plan.id, news.isMilestone else { return }
            wave += 1
            HapticPlayer.shared.play(.success)
        }
    }

    private func pentagon(_ palette: DotPalette) -> some View {
        let picture = DotPicture.goal(plan, palette: palette)
        return DotView(picture: picture, focus: week, wave: wave, lightsUp: true)
            .frame(maxWidth: .infinity, maxHeight: 420)
            .overlay {
                GeometryReader { space in
                    Color.clear.contentShape(Rectangle()).onTapGesture { place in
                        let step = min(space.size.width / picture.width, space.size.height / picture.height)
                        let x = (place.x - (space.size.width - picture.width * step) / 2) / step, y = (place.y - (space.size.height - picture.height * step) / 2) / step
                        let found = picture.dot(near: x, y)?.part
                        HapticPlayer.shared.play(.tick)
                        withAnimation(.smooth(duration: 0.25)) { week = found == week ? nil : found }
                    }
                }
            }
            .accessibilityElement()
            .accessibilityLabel("\(GoalWords.name(plan, stores)), \(GoalWords.place(plan))")
            .accessibilityValue(chosen.map { "Week \($0.number). \(GoalWords.week($0, plan, stores))" } ?? "\(plan.weeks.filter { $0.result == .reached }.count) weeks done")
            .accessibilityAdjustableAction { direction in
                let next = (week ?? plan.current?.number ?? 1) + (direction == .increment ? 1 : -1)
                week = min(max(next, 1), plan.weeks.count)
            }
    }

    @ViewBuilder private func proof(_ palette: DotPalette) -> some View {
        AtlasSection("How your body answered") {
            HStack(alignment: .top) {
                value("Start", plan.start, .leading)
                value("Now", plan.now, .center)
                value("Goal", plan.target, .trailing)
            }
            DotView(picture: .proof(plan, palette: palette)).frame(maxWidth: .infinity, maxHeight: 130)
                .accessibilityElement()
                .accessibilityLabel("One column for each week, up to the goal in the top row")
                .accessibilityValue(plan.weeks.compactMap { week in week.measured.map { "Week \(week.number): \(GoalWords.amount($0, plan.kind, stores))" } }.joined(separator: ", "))
            Text(GoalWords.proof(plan, stores)).font(.body)
            Text("One column for each week. The top row is your goal." + (plan.kind == .weight ? " Atlas uses the trend, so a single weigh-in decides nothing." : ""))
                .font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
        }
        if let next = plan.nextWeek, plan.state == .active {
            AtlasSection("Next week") {
                Text(GoalWords.next(next, plan: plan, stores: stores)).font(.title3)
                Text("Starts when this week is done.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    private func value(_ title: String, _ number: Double?, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 2) {
            Text(title).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            Text(number.map { GoalWords.amount($0, plan.kind, stores) } ?? "Not yet").font(.title2.weight(.light)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: Alignment(horizontal: side, vertical: .center))
        .accessibilityElement(children: .combine)
    }
}

/// Today's step as words, as a picture and as one button.
struct StepPanel: View {
    let stores: AthleteStores
    let plan: GoalPlan
    var others: [GoalPlan] = []
    var choose: (UUID) -> Void = { _ in }
    @State private var form: DayForm?
    @Environment(AppShell.self) private var shell: AppShell?
    @Environment(\.dynamicTypeSize) private var type

    private var all: [GoalPlan] { others.isEmpty ? [] : others }

    var body: some View {
        if let step = plan.todayStep {
            AtlasPanel {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                    if all.count > 1 { switcher }
                    let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
                    layout {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(plan.kind == .sleep ? "Tonight" : "Today").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                            Text(GoalWords.headline(step, plan: plan, stores: stores)).font(.title2).fixedSize(horizontal: false, vertical: true)
                            Text(GoalWords.reason(step, plan: plan, stores: stores)).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        button(step)
                    }
                    if step.reason != .rest { StepPictureView(stores: stores, plan: plan, step: step) }
                    if step.asksForWeight {
                        Button { form = .weight(.now) } label: { Label("Weigh in", systemImage: "scalemass") }.buttonStyle(ChipStyle())
                    }
                }
            }
            .sheet(item: $form) { DayFormSheet(stores: stores, form: $0).presentationDetents($0.isShort ? [.medium, .large] : [.large]).presentationBackground { AtlasRoom(isCalm: true) } }
        }
    }

    private var switcher: some View {
        HStack(spacing: 4) {
            ForEach(all) { item in
                Button {
                    HapticPlayer.shared.play(.tick)
                    choose(item.id)
                } label: {
                    Image(systemName: item.kind.symbol).font(.title3).frame(maxWidth: .infinity, minHeight: 46)
                        .background { if item.id == plan.id { Capsule().fill(Color.white.opacity(0.75)) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(GoalWords.name(item, stores))
                .accessibilityAddTraits(item.id == plan.id ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func button(_ step: GoalStep) -> some View {
        let role = plan.kind.hues.to
        if step.canTickOff {
            RoundAction(role: role, label: step.isDone ? "Take the tick back" : "Mark as done", symbol: "checkmark", isDone: step.isDone) {
                stores.goals.tick(step, isDone: !step.isDone)
                HapticPlayer.shared.play(step.isDone ? .tick : .confirm)
            }
            .accessibilityIdentifier("goal.tick")
        } else if step.isDone {
            Image(systemName: "checkmark").font(.title2.weight(.medium)).foregroundStyle(AtlasDesign.Ink.onPrimary).frame(width: 60, height: 60).background(AtlasDesign.Ink.primary, in: Circle()).accessibilityLabel("Done")
        } else if step.reason != .rest {
            switch plan.kind {
            case .sleep: EmptyView()
            case .weight:
                if case .weighIns = step.picture {
                    RoundAction(role: role, label: "Log your weight") { form = .weight(.now) }
                } else {
                    RoundAction(role: role, label: "Log a meal") { form = .meal(.now) }
                }
            case .run: RoundAction(role: role, label: "Start a run", symbol: "play") { shell?.sheet = .startWorkout(type: "run") }
            case .lift: RoundAction(role: role, label: "Start lifting", symbol: "play") { shell?.sheet = .startWorkout(type: "lift") }
            }
        }
    }
}

/// The dots of a step with the few words that place them.
struct StepPictureView: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let step: GoalStep

    var body: some View {
        let palette = Look.shared.palette
        VStack(alignment: .leading, spacing: 6) {
            DotView(picture: .step(step.picture, kind: plan.kind, palette: palette)).frame(maxWidth: .infinity)
            labels
        }
        .accessibilityElement()
        .accessibilityLabel(GoalWords.spoken(step.picture, stores: stores))
    }

    @ViewBuilder private var labels: some View {
        switch step.picture {
        case .night(let night):
            HStack(alignment: .top) {
                time(night.lightsLow, "lights low", .leading)
                Spacer()
                time(night.bed, "in bed", .center)
                Spacer()
                time(night.wake, "up", .trailing)
            }
            if night.usualBed != nil { line(.hrv, "Your usual night") }
        case .energyGap(let energy):
            line(.hrv, "About \(Words.whole(Double(energy.burned))) kcal used in a day")
            line(.energy, energy.eaten.map { "\(Words.whole(Double($0))) of \(Words.whole(Double(energy.target))) kcal eaten" } ?? "Nothing eaten yet today")
        case .weighIns: line(.hrv, "Weigh-ins of the last seven days")
        case .intervals(let parts):
            if let hard = parts.first(where: { $0.effort == .hard }), let pace = hard.pace {
                HStack { line(plan.kind.hues.to, "Fast: \(GoalWords.pace(pace))"); Spacer(minLength: 8); easy(parts) }
            } else { easy(parts) }
        case .sets(let sets): line(plan.kind.hues.to, "\(sets.filter { !$0.isWarmup }.map(\.reps).reduce(0, +)) working reps" + (sets.contains(where: \.isWarmup) ? " after \(sets.filter(\.isWarmup).count) warm-up sets" : ""))
        }
    }

    @ViewBuilder private func easy(_ parts: [StepPicture.Segment]) -> some View {
        if let pace = parts.first(where: { $0.effort == .easy })?.pace { line(plan.kind.hues.from, "Easy: \(GoalWords.pace(pace))") }
    }

    private func time(_ minutes: Int, _ name: String, _ side: HorizontalAlignment) -> some View {
        VStack(alignment: side, spacing: 0) {
            Text(Words.clock(minutes)).font(.footnote.weight(.medium)).monospacedDigit()
            Text(name).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    private func line(_ role: DotRole, _ text: String) -> some View {
        HStack(spacing: 6) { SignDot(role: role); Text(text).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
    }
}

/// News about a goal in one plain row.
struct NewsRow: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let news: GoalNews

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(GoalWords.title(news, plan, stores)).font(.headline)
            Text(GoalWords.detail(news, plan, stores)).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            HStack(spacing: 8) {
                if case .unused = news.kind {
                    Button("Continue") { stores.goals.resume(plan.id); stores.goals.seen(news) }.buttonStyle(ChipStyle(isOn: true))
                    Button("End it") { stores.goals.stop(plan.id); stores.goals.seen(news) }.buttonStyle(ChipStyle())
                } else {
                    Button("Got it") { withAnimation(.smooth(duration: 0.25)) { stores.goals.seen(news) } }.buttonStyle(ChipStyle())
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// The goal is reached: one full screen, short, and a picture to keep.
struct GoalReached: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let news: GoalNews
    let close: () -> Void
    @State private var wave = 0
    @State private var image: Image?

    var body: some View {
        let palette = Look.shared.palette
        ScrollView {
            VStack(spacing: AtlasDesign.Space.section) {
                DotView(picture: .goal(plan, palette: palette), wave: wave, lightsUp: true).frame(maxWidth: 420).padding(.top, AtlasDesign.Space.section).accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text(GoalWords.title(news, plan, stores)).font(.largeTitle.weight(.light)).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    Text(GoalWords.name(plan, stores)).font(.title3)
                    Text(GoalWords.detail(news, plan, stores)).font(.body).foregroundStyle(AtlasDesign.Ink.secondary).multilineTextAlignment(.center)
                }
                VStack(spacing: 12) {
                    if let image {
                        ShareLink(item: image, preview: SharePreview(GoalWords.name(plan, stores), image: image)) { Label("Share the picture", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity) }
                            .buttonStyle(AtlasActionStyle(emphasis: .secondary))
                    }
                    Button("Done", action: close).buttonStyle(AtlasActionStyle(emphasis: .primary))
                }
            }
            .padding(AtlasDesign.Space.gutter)
            .frame(maxWidth: AtlasDesign.Layout.readingWidth)
            .frame(maxWidth: .infinity)
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .atlasRoom()
        .task {
            HapticPlayer.shared.play(.achievement)
            try? await Task.sleep(for: .milliseconds(800))
            wave += 1
            image = GoalCard.render(plan, title: GoalWords.name(plan, stores), detail: GoalWords.detail(news, plan, stores), palette: palette)
        }
    }
}

/// The picture of a finished goal, for sharing.
private struct GoalCard: View {
    let picture: DotPicture
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 20) {
            Text("Atlas").font(AtlasDesign.TypeStyle.wordmark)
            DotPicture.Still(picture: picture).frame(width: 300)
            Text(title).font(.title.weight(.light))
            Text(detail).font(.body).multilineTextAlignment(.center)
        }
        .foregroundStyle(AtlasDesign.Ink.primary).padding(32).frame(width: 390)
        .background { AtlasRoom() }
        .environment(\.colorScheme, .light)
    }

    @MainActor static func render(_ plan: GoalPlan, title: String, detail: String, palette: DotPalette) -> Image? {
        let renderer = ImageRenderer(content: GoalCard(picture: .goal(plan, palette: palette), title: title, detail: detail))
        renderer.scale = 3
        return renderer.uiImage.map(Image.init(uiImage:))
    }
}
