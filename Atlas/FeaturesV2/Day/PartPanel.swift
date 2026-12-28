import SwiftUI

/// What rises when someone taps a part of the pentagon: the number, the one thing to add, and everything else that belongs there.
struct PartPanel: View {
    let stores: AthleteStores
    let shape: DayShape
    let response: ViewState<BodyResponse>
    let day: Date
    var isToday = true
    @Binding var part: DayPart
    var isTraining = false
    let run: (PartAction) -> Void
    @Environment(\.dynamicTypeSize) private var type
    @Environment(ShellSurface.self) private var surface: ShellSurface?

    private var parts: [DayPart] { shape.corners.map { DayPart($0.kind) } + [.body] }
    private var corner: DayShape.Corner? { shape.corners.first { DayPart($0.kind) == part } }

    var body: some View {
        let actions = stores.days.actions(for: part, on: day, inSession: isTraining)
        AtlasPanel(floats: true) {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
                switcher
                content(main: actions.first { $0.isMain })
                more(actions.filter { !$0.isMain })
            }
            .padding(.horizontal, -6).padding(.vertical, -4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("day.panel")
    }

    private var switcher: some View {
        HStack(spacing: 2) {
            ForEach(parts) { item in
                Button {
                    HapticPlayer.shared.play(.tick)
                    withAnimation(.smooth(duration: 0.22)) { part = item }
                } label: {
                    VStack(spacing: 4) {
                        PartBadge(role: item.role, symbol: item.symbol, size: 38)
                        // The largest text has no room for six names. The line below names the part that is open.
                        if !type.isAccessibilitySize { Text(item.shortTitle).font(.caption.weight(part == item ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.75) }
                    }
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background { if part == item { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(AtlasDesign.Paper.white(0.8)) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(part == item ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private func content(main: PartAction?) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(isToday ? part.title : "\(part.title), \(day.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                switch part {
                case .body: readings
                case .goalStep: goalStep
                case .training: training
                default:
                    if let corner {
                        if corner.amount == nil { Text(corner.figure).font(.title2) } else { Figure(value: corner.figure, note: corner.note, isSmall: type.isAccessibilitySize) }
                        if corner.kind == .sleep, let night = source { Text(night).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
                        if corner.isOver { Text("Above the target").font(AtlasDesign.TypeStyle.support) }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            if let main { button(main) }
        }
    }

    @ViewBuilder private func button(_ action: PartAction) -> some View {
        if case .tickOffStep = action.kind {
            let step = stores.goals.leading?.todayStep
            if let step, step.canTickOff || step.isDone {
                RoundAction(role: .goalStep, label: step.isDone ? "Take the tick back" : "Mark today’s step as done", symbol: "checkmark", isDone: step.isDone) { run(action) }
                    .disabled(!step.canTickOff)
            }
        } else {
            RoundAction(role: part.role, label: action.title, symbol: action.symbol) { run(action) }
                .accessibilityIdentifier("day.add")
        }
    }

    // MARK: - What each part shows

    private var source: String? {
        stores.recovery.vitals[.sleepHours]?.days.first { Calendar.current.isDate($0.day, inSameDayAs: day) }.flatMap { stores.recovery.name(of: $0.source) ?? $0.source.deviceName }
    }

    @ViewBuilder private var training: some View {
        let names = stores.history.current.workouts.suffix(40).filter { Calendar.current.isDate($0.startedAt, inSameDayAs: day) }
        if let corner {
            Text(names.isEmpty ? corner.figure : names.map { $0.title ?? "Workout" }.formatted(.list(type: .and))).font(.title2).lineLimit(3)
            let minutes = names.compactMap(\.seconds).reduce(0, +) / 60
            if minutes >= 1 {
                Text(Words.minutes(Int(minutes.rounded()))).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            } else if isToday, names.isEmpty, corner.target == 0 {
                Text("Your week is on schedule without a session today.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private var goalStep: some View {
        if isToday, let plan = stores.goals.leading, let step = plan.todayStep {
            Text(GoalWords.headline(step, plan: plan, stores: stores)).font(.title2)
            Text(GoalWords.reason(step, plan: plan, stores: stores)).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
        } else if let corner, corner.value != nil {
            Text(corner.figure).font(.title2)
        } else {
            Text(isToday ? "No goal yet" : "No goal on this day").font(.title2)
            if isToday { Text("Pick one and Atlas plans the weeks.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
    }

    @ViewBuilder private var readings: some View {
        if let value = response.value, !value.parts.isEmpty {
            ForEach(value.parts) { part in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    SignDot(role: DotRole(part.sign))
                    Text(part.sign.title).font(.subheadline)
                    Spacer(minLength: 4)
                    Text(part.number).font(.body.monospacedDigit())
                    Text("usual \(part.usualNumber)").font(AtlasDesign.TypeStyle.support.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(part.spoken)
            }
        } else if case .insufficientData(let days, let needed) = response, days < needed {
            Text("\(needed - days) more \(needed - days == 1 ? "night" : "nights")").font(.title2)
            Text("Then Atlas knows what is normal for you.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
        } else {
            Text("No readings").font(.title2)
            Text("A watch or band fills the middle. You can’t log it yourself.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    /// Everything else that can be added here. A small screen scrolls through it.
    @ViewBuilder private func more(_ actions: [PartAction]) -> some View {
        ScrollView {
            ActionGrid {
                ForEach(actions) { action in
                    ActionTile(action.title, symbol: action.symbol) { run(action) }.accessibilityIdentifier("day.action.\(action.title)")
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .frame(maxHeight: tallest)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var tallest: CGFloat { (surface?.height).flatMap { $0 > 0 ? $0 * (type.isAccessibilitySize ? 0.24 : 0.28) : nil } ?? 240 }
}
