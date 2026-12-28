import SwiftUI

/// Every day as a small pentagon. A month reads as a picture of how it went.
struct CalendarPage: View {
    let stores: AthleteStores
    @State private var path: [Date] = []
    @State private var position: Date?
    @Environment(\.dismiss) private var dismiss

    /// From the first day with data, a year back at least once older months are read, up to now.
    private var months: [Date] {
        let calendar = Calendar.current, now = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        let known = [stores.history.current.workouts.first?.startedAt, stores.days.known.compactMap { $0.day.date(calendar: calendar) }.min()].compactMap(\.self).min() ?? now
        let first = calendar.dateInterval(of: .month, for: min(known, now))?.start ?? now
        let count = min(max(calendar.dateComponents([.month], from: first, to: now).month ?? 0, 0), 120)
        return (0...count).reversed().compactMap { calendar.date(byAdding: .month, value: -$0, to: now) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
                    ForEach(months, id: \.self) { month in MonthGrid(stores: stores, month: month) { path.append($0) } }
                }
                .scrollTargetLayout()
                .padding(.horizontal, AtlasDesign.Space.gutter).padding(.bottom, AtlasDesign.Space.section)
                .frame(maxWidth: AtlasDesign.Layout.readingWidth).frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom)
            .foregroundStyle(AtlasDesign.Ink.primary)
            .atlasRoom()
            .navigationTitle("Calendar").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(for: Date.self) { PastDayPage(stores: stores, day: $0, toToday: { dismiss() }) }
        }
        .tint(AtlasDesign.Ink.primary)
        .presentationBackground { AtlasRoom() }
        .task { await stores.days.readYear() }
    }
}

private struct MonthGrid: View {
    let stores: AthleteStores
    let month: Date
    let open: (Date) -> Void
    @State private var failed = false
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let shapes = stores.days.month(month), calendar = Calendar.current, days = days(calendar), palette = Look.shared.palette
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            HStack(alignment: .firstTextBaseline) {
                Text(month.formatted(.dateTime.month(.wide).year())).font(AtlasDesign.TypeStyle.heading).accessibilityAddTraits(.isHeader)
                Spacer()
                if stores.days.loading.contains(month) { Text("Reading").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 10) {
                ForEach(0..<7, id: \.self) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(calendar.firstWeekday - 1 + index) % 7]).font(.caption).foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, day in
                    if let day { SmallDay(day: day, shape: shapes.days[day], palette: palette, open: open) } else { Color.clear.frame(height: 1) }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            if failed, !shapes.isLoaded { LoadRetry("Couldn’t load this month.") { await load() } }
        }
        .task(id: month) { await load() }
    }

    private func load() async { failed = await stores.days.load(month: month) != nil }

    private func days(_ calendar: Calendar) -> [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let empty = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: empty) + range.map { calendar.date(byAdding: .day, value: $0 - 1, to: month) }
    }
}

private struct SmallDay: View {
    let day: Date
    let shape: MonthShapes.Small?
    let palette: DotPalette
    let open: (Date) -> Void

    var body: some View {
        let calendar = Calendar.current, isToday = calendar.isDateInToday(day), isAhead = day > .now
        Button { open(day) } label: {
            VStack(spacing: 3) {
                if isAhead {
                    Color.clear.aspectRatio(1.05, contentMode: .fit)
                } else {
                    DotPicture.Still(picture: shape.map { .small($0, palette: palette) } ?? .smallEmpty(palette: palette), use: DisplayUse.now(false)).aspectRatio(1.05, contentMode: .fit)
                }
                Text("\(calendar.component(.day, from: day))").font(.caption.weight(isToday ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isToday ? AtlasDesign.Ink.onPrimary : isAhead ? AtlasDesign.Ink.secondary.opacity(0.6) : AtlasDesign.Ink.primary)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background { if isToday { Capsule().fill(AtlasDesign.Ink.primary) } }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .disabled(isAhead)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(shape.map { small in
            let done = small.parts.filter { $0.value >= 1 }.count
            return small.isComplete ? "Everything done" : "\(done) of \(small.kinds.count) parts done"
        } ?? "Nothing logged")
    }
}

/// A day as it ended. Tapping a part adds what was forgotten, to that day.
struct PastDayPage: View {
    let stores: AthleteStores
    let day: Date
    let toToday: () -> Void
    @State private var part: DayPart?
    @State private var form: DayForm?

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        let shape = stores.days.shape(on: day), body = stores.days.body(on: day)
        ScrollView {
            VStack(spacing: AtlasDesign.Space.section) {
                VStack(spacing: AtlasDesign.Space.inset) {
                    if let shape {
                        DayPentagon(shape: shape, response: body.map { .ready($0) } ?? .empty, part: $part, lightsUp: true, canTap: stores.sharing.scope.canEdit)
                            .containerRelativeFrame(.vertical) { height, _ in min(height * 0.52, 430) }.frame(maxWidth: .infinity)
                        Text(shape.words(isPast: !isToday)).font(.title3).multilineTextAlignment(.center)
                        BodyWords(response: body.map { .ready($0) } ?? .empty) { form = .readings }
                        if shape.isTargetAssumed { Text("Compared with the first food target Atlas knows.").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary) }
                    } else {
                        DotView(picture: .pentagon(size: 9, core: 3, parts: DayShape.Kind.allCases.map { .init(DotRole($0), 0) }, body: [], palette: Look.shared.palette)).frame(maxHeight: 300).accessibilityHidden(true)
                        Text("Nothing was logged on this day.").font(.title3)
                        if stores.sharing.scope.canEdit {
                            HStack {
                                Button("Add a meal") { form = .meal(day) }.buttonStyle(ChipStyle())
                                Button("Add a workout") { form = .finished(day) }.buttonStyle(ChipStyle())
                            }
                        }
                    }
                }
                details
            }
            .padding(.horizontal, AtlasDesign.Space.gutter).padding(.bottom, part == nil ? AtlasDesign.Space.section : 260)
            .frame(maxWidth: AtlasDesign.Layout.readingWidth).frame(maxWidth: .infinity)
        }
        .onScrollPhaseChange { _, phase in if phase == .interacting, part != nil { withAnimation(.smooth(duration: 0.24)) { part = nil } } }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .atlasRoom()
        .overlay(alignment: .bottom) {
            if let open = part, let shape {
                PartPanel(stores: stores, shape: shape, response: body.map { .ready($0) } ?? .empty, day: day, isToday: isToday, part: Binding { open } set: { part = $0 }) { action in form = action.form }
                    .padding(.horizontal, 12).padding(.bottom, 8).frame(maxWidth: AtlasDesign.Layout.readingWidth)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationTitle(day.formatted(.dateTime.weekday(.wide))).pageSubtitle(day.formatted(.dateTime.month(.wide).day().year())).navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Today", action: toToday) } }
        .sheet(item: $form, onDismiss: { Task { await stores.days.changed(on: day) } }) { form in
            DayFormSheet(stores: stores, form: form).presentationDetents(form.isShort ? [.medium, .large] : [.large]).presentationBackground { AtlasRoom(isCalm: true) }
        }
    }

    @ViewBuilder private var details: some View {
        let calendar = Calendar.current
        let meals = stores.fuel.meals.filter { calendar.isDate($0.date, inSameDayAs: day) }.sorted { $0.date < $1.date }
        let workouts = stores.history.current.workouts.filter { calendar.isDate($0.startedAt, inSameDayAs: day) }
        if !workouts.isEmpty {
            AtlasSection("Workouts") {
                VStack(spacing: 0) { ForEach(workouts, id: \.id) { row in AtlasRow(row.title ?? row.workoutType.athleteTitle, detail: Words.time(row.startedAt), value: row.seconds.map { Words.minutes(Int($0 / 60)) }) } }
            }
        }
        if !meals.isEmpty {
            AtlasSection("Meals") {
                VStack(spacing: 0) { ForEach(meals) { meal in AtlasRow(meal.name, detail: Words.time(meal.date), value: meal.kcal.map { "\($0.formatted()) kcal" }) } }
            }
        }
        if let night = stores.recovery.nights.first(where: { calendar.isDate($0.day, inSameDayAs: day) }), night.asleep.duration > 0 {
            AtlasSection("Night") { AtlasRow("\(Words.time(night.asleep.start)) to \(Words.time(night.asleep.end))", value: Words.hours(night.asleep.duration / 3_600)) }
        }
    }
}
