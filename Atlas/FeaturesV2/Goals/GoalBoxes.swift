import SwiftUI

/// The week that runs now: which sessions it has, on which days, and what is done.
struct GoalWeekBox: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let outline: GoalOutline

    var body: some View {
        if let week = plan.current, let details = outline.current {
            AtlasBox("Week \(week.number) of \(plan.weeks.count)") {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                    if plan.kind.isDaily { days(week, from: details.from) } else { sessions(details) }
                    if let next = plan.nextWeek {
                        Text("Next week: \(GoalWords.next(next, plan: plan, stores: stores))").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                }
            } more: {
                Text("\(GoalWords.date(details.from)) to \(GoalWords.date(details.to))").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    private func sessions(_ week: GoalOutline.Week) -> some View {
        RowStack {
            ForEach(week.sessions) { session in
                AtlasRow(GoalWords.kind(session), detail: GoalWords.text(session, plan: plan, stores: stores), value: session.isDone ? "Done" : session.day.map { GoalWords.day($0).capitalizedFirst } ?? "Any day") {
                    DoneMark(isDone: session.isDone)
                }
            }
        }
    }

    /// Seven evenings or days in a row. The form says how each one went, so it reads without color.
    private func days(_ week: GoalWeek, from first: Date) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(week.slots.enumerated()), id: \.offset) { index, slot in
                let day = Calendar.current.date(byAdding: .day, value: index, to: first) ?? first
                VStack(spacing: 6) {
                    Text(day.formatted(.dateTime.weekday(.abbreviated))).font(.caption).foregroundStyle(AtlasDesign.Ink.secondary).lineLimit(1).minimumScaleFactor(0.5)
                    DoneMark(isDone: slot == .done, isMissed: slot == .missed, isPaused: slot == .paused)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement()
                .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))), \(slot == .done ? "done" : slot == .missed ? "missed" : slot == .paused ? "paused" : "open")")
            }
        }
    }
}

/// Whether something is done: a dark disc with a check, a crossed ring, or an open ring.
struct DoneMark: View {
    var isDone = false
    var isMissed = false
    var isPaused = false
    @ScaledMetric(relativeTo: .body) private var side = 28.0

    var body: some View {
        ZStack {
            if isDone {
                Circle().fill(AtlasDesign.Ink.primary)
                Image(systemName: "checkmark").font(.system(size: side * 0.42, weight: .bold)).foregroundStyle(AtlasDesign.Ink.onPrimary)
            } else {
                Circle().strokeBorder(AtlasDesign.Ink.primary.opacity(isMissed || isPaused ? 0.25 : 0.55), lineWidth: 1.5)
                if isMissed || isPaused { Image(systemName: isPaused ? "pause" : "minus").font(.system(size: side * 0.36, weight: .bold)).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
        }
        .frame(width: min(side, 40), height: min(side, 40))
        .accessibilityHidden(true)
    }
}

extension DotPicture {
    /// Every week of a plan as one column. Test weeks stand taller, and the week that runs now is brought forward.
    static func planned(_ plan: GoalPlan, palette: DotPalette) -> DotPicture {
        let thick = plan.weeks.count > 10 ? 2 : plan.weeks.count > 6 ? 3 : 4, step = thick + 1, rows = 6, hues = plan.kind.hues
        return grid(columns: max(plan.weeks.count * step - 1, 1), rows: rows, palette: palette) { x, y in
            guard x % step < thick, plan.weeks.indices.contains(x / step) else { return nil }
            let week = plan.weeks[x / step], isTest = week.mark != nil, height = isTest ? rows : 4
            guard rows - y <= height else { return nil }
            let share = Double(min(week.done, week.needed)) / Double(max(week.needed, 1)), filled = Int((share * Double(height)).rounded())
            let isOn = week.result == .reached || (week.result != .paused && rows - y <= filled)
            return Cell(isTest ? .hrv : week.number * 2 > plan.weeks.count ? hues.to : hues.from, lit: isOn ? 1 : 0, hint: week.result == .running ? 1 : isTest ? 0.55 : 0.2, part: week.number)
        }
    }
}

/// How long the plan is, how it works and when it tests what changed.
struct GoalPlanBox: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let outline: GoalOutline

    var body: some View {
        AtlasBox("The plan") {
            GoalPlanFacts(stores: stores, plan: plan, outline: outline)
        } more: {
            NavigationLink("All \(plan.weeks.count) weeks") { GoalWeeksPage(stores: stores, plan: plan, outline: outline) }.accessibilityIdentifier("goal.weeks")
        }
    }
}

/// The facts of a plan, also shown before a goal starts.
struct GoalPlanFacts: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let outline: GoalOutline
    @Environment(\.dynamicTypeSize) private var type

    private var sessions: Int { plan.weeks.first?.slots.count ?? 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            VStack(spacing: 6) {
                DotView(picture: .planned(plan, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 74).accessibilityHidden(true)
                HStack {
                    Text(GoalWords.date(outline.from))
                    Spacer(minLength: 8)
                    Text(GoalWords.date(outline.to))
                }
                .font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true)
            }
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            layout {
                fact("\(plan.weeks.count) weeks", "until \(GoalWords.date(outline.to))")
                fact(plan.kind.isDaily ? "5 of 7" : "\(sessions)", plan.kind.isDaily ? "\(GoalWords.unit(plan.kind, 7)) a week" : "\(GoalWords.unit(plan.kind, sessions)) a week")
                if let mark = outline.nextMark { fact(GoalWords.date(mark.to), "next test: \(GoalWords.amount(mark.expected, plan.kind, stores))") }
            }
            Text(GoalWords.method(plan.kind, sessions: sessions, target: plan.target, stores: stores)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            Text("The taller columns are test weeks. " + GoalWords.repeats).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fact(_ value: String, _ name: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title3.weight(.medium)).monospacedDigit()
            Text(name).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Every week with its dates, its sessions and what the body should show at the end.
struct GoalWeeksPage: View {
    let stores: AthleteStores
    let plan: GoalPlan
    let outline: GoalOutline

    /// Blocks end with a test week.
    private var blocks: [[GoalOutline.Week]] {
        outline.weeks.reduce(into: [[]]) { blocks, week in
            if blocks.last?.last?.isMark == true { blocks.append([]) }
            blocks[blocks.count - 1].append(week)
        }
    }

    var body: some View {
        AtlasPage(spacing: AtlasDesign.Space.inset) {
            Text(GoalWords.method(plan.kind, sessions: plan.weeks.first?.slots.count ?? 2, target: plan.target, stores: stores)).font(.body).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, weeks in
                if let first = weeks.first, let last = weeks.last {
                    AtlasBox(first.number == last.number ? "Week \(first.number)" : "Weeks \(first.number) to \(last.number)") {
                        VStack(spacing: 0) { ForEach(weeks) { row($0) } }
                    }
                }
            }
            Text("The numbers of later weeks are what the plan expects. Atlas sets the exact ones when a week begins, from what you did. " + GoalWords.repeats)
                .font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .navigationTitle("The plan").pageSubtitle(GoalWords.name(plan, stores)).navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ week: GoalOutline.Week) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(week.isMark ? "Week \(week.number), test" : "Week \(week.number)").font(.body.weight(week.result == .running ? .semibold : .regular))
                if week.result == .running { Text("now").font(.footnote.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 2).foregroundStyle(AtlasDesign.Ink.onPrimary).background(AtlasDesign.Ink.primary, in: Capsule()) }
                Spacer(minLength: 8)
                Text("\(GoalWords.date(week.from)) to \(GoalWords.date(week.to))").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            if let own = plan.weeks.first(where: { $0.number == week.number }), week.sessions.isEmpty || week.result != .ahead, plan.weeks.indices.contains(week.number - 1) {
                if own.result != .ahead { Text(GoalWords.week(own, plan, stores)).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
            ForEach(week.sessions) { session in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(GoalWords.kind(session)).foregroundStyle(AtlasDesign.Ink.secondary)
                    Spacer(minLength: 8)
                    Text(GoalWords.text(session, plan: plan, stores: stores)).multilineTextAlignment(.trailing)
                }
                .font(AtlasDesign.TypeStyle.support)
            }
            if week.isMark || plan.kind == .weight {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(week.isMark ? "Your body should show" : "Your trend by then").foregroundStyle(AtlasDesign.Ink.secondary)
                    Spacer(minLength: 8)
                    Text(GoalWords.amount(week.expected, plan.kind, stores)).fontWeight(.medium).monospacedDigit()
                }
                .font(AtlasDesign.TypeStyle.support)
            }
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5).padding(.top, 6)
        }
        .padding(.top, 10)
        .accessibilityElement(children: .combine)
    }
}

/// Where it began, where the body is now and where it should get, each with its day.
struct GoalProofBox: View {
    let stores: AthleteStores
    let plan: GoalPlan
    var outline: GoalOutline?
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        AtlasBox("Start, now and goal") {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                layout {
                    value("Start", plan.start, GoalWords.date(plan.startedOn))
                    value("Now", plan.now, plan.now == nil ? "not measured yet" : basis)
                    value("Goal", plan.target, outline.map { "by \(GoalWords.date($0.to))" } ?? "")
                }
                DotView(picture: .proof(plan, outline: outline, palette: Look.shared.palette)).frame(maxWidth: .infinity, maxHeight: 130)
                    .accessibilityElement()
                    .accessibilityLabel("One column for each week, up to the goal in the top row")
                    .accessibilityValue(plan.weeks.compactMap { week in week.measured.map { "Week \(week.number): \(GoalWords.amount($0, plan.kind, stores))" } }.joined(separator: ", "))
                HStack {
                    Text("Week 1")
                    Spacer()
                    Text("Week \(plan.weeks.count)")
                }
                .font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true)
                Text(GoalWords.proof(plan, stores)).font(.body).fixedSize(horizontal: false, vertical: true)
                Text((outline == nil ? "Each column is one week, and the top row is your goal." : "Each column is one week. The faint part is the plan, and the solid part is what your body showed.") + (plan.kind == .weight ? " Atlas uses the trend, so a single weigh-in decides nothing." : ""))
                    .font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var basis: String {
        switch plan.kind { case .sleep: "last 7 nights"; case .weight: "last 7 days"; case .run: "last 4 weeks"; case .lift: "last sessions" }
    }

    private func value(_ title: String, _ number: Double?, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            Text(number.map { GoalWords.amount($0, plan.kind, stores) } ?? "Open").font(.title2.weight(.light)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
