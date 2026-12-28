import SwiftUI

extension DotPicture {
    /// A day with what new entries would add to it. The added part has half-size dots until it is saved.
    static func adding(_ added: [DayShape.Kind: Double], to shape: DayShape, body: BodyResponse?, palette: DotPalette) -> DotPicture {
        let parts = shape.corners.map { corner in Part(DotRole(corner.kind), corner.value ?? 0, usual: added[corner.kind].map { min((corner.value ?? 0) + $0, 1) } ?? 0) }
        let signs = (body?.parts ?? []).map { Part(DotRole($0.sign), $0.position) }
        return pentagon(parts: parts, body: signs, signs: signs.count, palette: palette)
    }
}

/// The picture of an answer. Everything in it was on this phone already.
struct AnswerPicture: View {
    let stores: AthleteStores
    let picture: AskPicture

    var body: some View {
        switch picture.content {
        case .series(let metric, let stretches, let shown): SeriesPicture(stores: stores, metric: metric, stretches: stretches, shown: shown)
        case .versus(let metric, let before, let after): VersusPicture(stores: stores, metric: metric, facts: [before, after])
        case .day(let day): DayAnswerPicture(stores: stores, day: day)
        case .lift(let id, let name, let points): LiftPicture(stores: stores, id: id, name: name, points: points)
        case .goal(let id): GoalAnswerPicture(stores: stores, id: id)
        case .share(let now, let target): SharePicture(stores: stores, now: now, target: target)
        }
    }
}

/// One metric over time. Touch a column to read it, or pick a longer stretch.
private struct SeriesPicture: View {
    let stores: AthleteStores
    let metric: AskMetric
    let stretches: [AskPicture.Stretch]
    @State var shown: Int
    @State private var chosen: Int?

    var body: some View {
        let stretch = stretches[min(max(shown, 0), stretches.count - 1)]
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Text(AskWords.name(metric)).font(.headline).accessibilityAddTraits(.isHeader)
            DotChart(bars: stretch.points.map { bar($0, stretch.step) }, role: metric.role, form: metric.isLevel ? .level : .amount, name: "\(AskWords.name(metric)), \(name(stretch.step))", tallest: 130, chosen: $chosen)
            if let mean = stretch.mean, chosen == nil {
                Text("\(text(mean)) on average\(metric.addsUp ? (stretch.step == .day ? " a day" : stretch.step == .week ? " a week" : " a month") : "")").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            if stretches.count(where: \.hasEnough) > 1 {
                ChipFlow {
                    ForEach(stretches.indices, id: \.self) { index in
                        if stretches[index].hasEnough {
                            Button(name(stretches[index].step)) {
                                (shown, chosen) = (index, nil)
                                HapticPlayer.shared.play(.tick)
                            }
                            .buttonStyle(ChipStyle(isOn: index == shown))
                        }
                    }
                }
            }
        }
    }

    private func name(_ step: AskPicture.Step) -> String { switch step { case .day: "2 weeks"; case .week: "8 weeks"; case .month: "6 months" } }
    private func text(_ value: Double) -> String { stores.ask.text(AskValue(amount: value, unit: metric.unit)) }

    private func bar(_ point: AskPicture.Point, _ step: AskPicture.Step) -> DotChart.Bar {
        let name = switch step {
        case .day: point.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .week: "Week of \(point.date.formatted(.dateTime.month(.abbreviated).day()))"
        case .month: point.date.formatted(.dateTime.month(.wide))
        }
        let suffix = step != .day && !metric.addsUp ? " on average" : ""
        return .init(point.value, name: name, text: point.value.map { text($0) + suffix } ?? "")
    }
}

/// Two stretches of time as two bars on one scale.
private struct VersusPicture: View {
    let stores: AthleteStores
    let metric: AskMetric
    /// The earlier one first.
    let facts: [AskFact]

    var body: some View {
        let most = max(facts.map(\.value.amount).max() ?? 1, 0.0001)
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Text(AskWords.name(metric)).font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(fact.days.map(AskWords.days) ?? "").foregroundStyle(AtlasDesign.Ink.secondary)
                        Spacer(minLength: 8)
                        Text(stores.ask.text(fact)).fontWeight(.medium).monospacedDigit()
                    }
                    .font(.subheadline)
                    DotView(picture: .bar(fact.value.amount / most, metric.role, dots: 36, rows: 3, palette: Look.shared.palette)).frame(maxWidth: .infinity).accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct DayAnswerPicture: View {
    let stores: AthleteStores
    let day: Date

    var body: some View {
        if let shape = stores.days.shape(on: day) {
            let words = shape.words(isPast: !Calendar.current.isDateInToday(day), taps: false)
            VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                Text(Words.day(day)).font(.headline).accessibilityAddTraits(.isHeader)
                DotView(picture: .day(shape, body: stores.days.body(on: day), palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 170).accessibilityHidden(true)
                Text(words).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }
}

private struct LiftPicture: View {
    let stores: AthleteStores
    let id: UUID
    let name: String
    let points: [AskPicture.Point]
    @State private var chosen: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Text("\(name), estimated maximum").font(.headline).accessibilityAddTraits(.isHeader)
            DotChart(bars: points.map { point in .init(point.value, name: point.date.formatted(.dateTime.month(.abbreviated).day()), text: point.value.map { GoalWords.load($0, stores) } ?? "") },
                     role: .training, form: .level, name: "\(name), estimated maximum", tallest: 130, chosen: $chosen)
        }
    }
}

private struct GoalAnswerPicture: View {
    let stores: AthleteStores
    let id: UUID

    var body: some View {
        if let plan = stores.goals.plans.first(where: { $0.id == id }) {
            NavigationLink { AtlasPage { GoalPage(stores: stores, plan: plan) }.navigationTitle(GoalWords.name(plan, stores)).navigationBarTitleDisplayMode(.inline) } label: {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                    Text(GoalWords.name(plan, stores)).font(.headline)
                    DotView(picture: .goal(plan, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 170).accessibilityHidden(true)
                    Text(GoalWords.sentence(plan, stores)).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary).multilineTextAlignment(.leading)
                }
                .foregroundStyle(AtlasDesign.Ink.primary)
            }
            .buttonStyle(PressStyle())
        }
    }
}

private struct SharePicture: View {
    let stores: AthleteStores
    let now: AskFact
    let target: AskFact

    /// A pace gets better when it goes down.
    private var share: Double { target.value.unit == .secondsPerKilometer ? target.value.amount / max(now.value.amount, 0.0001) : now.value.amount / max(target.value.amount, 0.0001) }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            if case .target(let kind) = now.subject { Text(AskWords.target(kind)).font(.headline).accessibilityAddTraits(.isHeader) }
            Text("\(stores.ask.text(now)) now, target \(stores.ask.text(target))").font(.subheadline).monospacedDigit()
            DotView(picture: .bar(share, .goalStep, dots: 36, rows: 3, palette: Look.shared.palette)).frame(maxWidth: .infinity).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}
