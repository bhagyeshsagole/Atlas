import SwiftUI

extension DotPicture {
    /// One day from midnight to midnight, half an hour for each column. The night is a band, a workout is as wide as it was long, and meals are short columns.
    static func dayLine(_ stream: DayTimelineStream, events: [DayTimelineStream.Event], selected: String? = nil, palette: DotPalette) -> DotPicture {
        let columns = 48, rows = 5
        func column(_ date: Date) -> Int { min(Int(stream.position(date) * Double(columns)), columns - 1) }
        var cells: [Int: [Int: Cell]] = [:]
        func paint(_ range: ClosedRange<Int>, _ height: ClosedRange<Int>, _ cell: Cell) { for x in range { for y in height { cells[x, default: [:]][y] = cell } } }
        if let wake = events.last(where: { $0.kind == .wake }), column(wake.start) > 0 { paint(0...(column(wake.start) - 1), 1...3, Cell(.sleep, lit: 1)) }
        if let bed = events.last(where: { $0.kind == .bedtime }) { paint(column(bed.start)...(columns - 1), 1...3, Cell(.sleep, hint: 1)) }
        for (index, event) in events.enumerated() {
            let from = column(event.start), to = max(from, event.end.map { column($0.addingTimeInterval(-1)) } ?? from), part = event.id == selected ? 1 : 0
            switch event.kind {
            case .wake, .bedtime: break
            case .workout, .climb, .hangboard: paint(from...to, 0...4, Cell(.training, lit: 1, part: part))
            case .planned, .coachNote: paint(from...to, 0...4, Cell(.training, hint: 1, part: part))
            case .meal: paint(from...from, 1...4, Cell(.energy, lit: 1, part: part))
            case .water, .caffeine, .supplement: paint(from...from, 3...4, Cell(.protein, lit: 1, part: part))
            case .tag: paint(from...from, (index % 2 + 3)...(index % 2 + 3), Cell(.goalStep, lit: 1, part: part))
            }
        }
        return grid(columns: columns, rows: rows, palette: palette) { x, y in cells[x]?[y] ?? Cell(.sleep) }
    }
}

/// The day in one line of dots. A finger on it reads the entries.
struct DayLine: View {
    let stores: AthleteStores
    var now = Date()
    var expanded = false
    @State private var selection: DayTimelineStream.Event?
    @Environment(\.dynamicTypeSize) private var type
    private var stream: DayTimelineStream { stores.today.timeline(on: now) }

    private func title(_ item: DayTimelineStream.Event) -> String {
        let name = item.title.isEmpty ? item.kind.rawValue.athleteTitle : item.title
        return item.isPlanned && item.kind != .bedtime ? "Planned \(name.lowercased())" : name
    }

    var body: some View {
        let stream = stream, events = stores.today.disciplines.home(stream.events) { $0.discipline }
        VStack(alignment: .leading, spacing: expanded ? AtlasDesign.Space.related : 2) {
            if !expanded { heading(selection.map { [$0] } ?? stream.headline(at: now, shown: events)) }
            track(stream, events)
            if expanded, events.isEmpty { Text("Nothing on your day yet.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
            if expanded {
                VStack(spacing: 0) {
                    ForEach(events) { event in
                        Button { selection = event } label: { AtlasRow(title(event), detail: event.id == selection?.id ? event.detail : nil, value: Words.time(event.start)) }
                            .fontWeight(event.id == selection?.id ? .semibold : nil).buttonStyle(PressStyle()).accessibilityAddTraits(event.id == selection?.id ? .isSelected : [])
                    }
                }
            }
        }
        .onChange(of: selection?.id) { _, id in if id != nil { HapticPlayer.shared.play(.tick) } }
    }

    /// The name of the bar, the wake time and what comes next, and the way to all entries. A finger on the bar shows its entry instead.
    private func heading(_ entries: [DayTimelineStream.Event]) -> some View {
        NavigationLink { TimelinePage(stores: stores, now: now) } label: {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            layout {
                Text("Your day").font(AtlasDesign.TypeStyle.heading).layoutPriority(1)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        if !type.isAccessibilitySize { HStack(alignment: .firstTextBaseline, spacing: 14) { ForEach(entries) { entry($0).fixedSize() } } }
                        // Two lines take no more height than the row has anyway.
                        VStack(alignment: type.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                            ForEach(entries) { entry($0) }
                            if entries.isEmpty { Text("Nothing on it yet") }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: type.isAccessibilitySize ? .leading : .trailing)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(AtlasDesign.Ink.secondary.opacity(0.6)).accessibilityHidden(true)
                }
                .font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            .frame(minHeight: AtlasDesign.Layout.hit)
            .foregroundStyle(AtlasDesign.Ink.primary)
        }
        .buttonStyle(PressStyle()).accessibilityAddTraits(.isHeader).accessibilityHint("Opens all entries of the day").accessibilityIdentifier("today.day")
    }

    private func entry(_ event: DayTimelineStream.Event) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title(event)).lineLimit(type.isAccessibilitySize ? 2 : 1)
            Text(Words.time(event.start)).monospacedDigit().fixedSize()
        }
    }

    private func track(_ timeline: DayTimelineStream, _ marks: [DayTimelineStream.Event]) -> some View {
        VStack(spacing: 6) {
            DotView(picture: .dayLine(timeline, events: marks, selected: selection?.id, palette: Look.shared.palette), focus: selection.map { [.wake, .bedtime].contains($0.kind) ? nil : 1 } ?? nil)
                .overlay {
                    GeometryReader { bounds in
                        let place = timeline.position(now) * bounds.size.width
                        Capsule().fill(AtlasDesign.Ink.primary).frame(width: 2, height: bounds.size.height + 10).position(x: place, y: bounds.size.height / 2)
                        Color.clear.contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                                if let found = timeline.nearest(to: timeline.date(at: gesture.location.x / max(bounds.size.width, 1))), marks.contains(found) { selection = found }
                            })
                    }
                }
            HStack(spacing: 0) {
                ForEach(type.isAccessibilitySize ? [0, 12] : [0, 6, 12, 18], id: \.self) { hour in
                    Text((Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: now) ?? now).formatted(.dateTime.hour())).font(.caption).foregroundStyle(AtlasDesign.Ink.secondary)
                        .lineLimit(1).minimumScaleFactor(0.4).padding(.trailing, 6).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Day timeline")
        .accessibilityValue(marks.map { title($0) + " at " + Words.time($0.start) }.joined(separator: ", "))
    }
}

struct TimelinePage: View {
    let stores: AthleteStores
    var now = Date()
    var body: some View {
        AtlasPage { DayLine(stores: stores, now: now, expanded: true) }
            .navigationTitle("Your day").navigationBarTitleDisplayMode(.inline)
    }
}

/// A race within two weeks, or a wall that is reset within one.
struct UpcomingEvent: View {
    let stores: AthleteStores

    private func left(_ days: Int) -> String { days == 0 ? "today" : days == 1 ? "tomorrow" : "in \(days) days" }

    var body: some View {
        let sports = stores.today.disciplines
        if let next = stores.endurance.nextRace, next.days <= 14, sports.shows(next.race.distance.isTriathlon ? .triathlon : .running) {
            AtlasSection("Coming up") {
                NavigationLink { RacePage(stores: stores, id: next.race.id) } label: { AtlasRow(next.race.name, detail: next.race.day.formatted(.dateTime.weekday(.wide).month().day()), value: left(next.days), opens: true) }.buttonStyle(PressStyle())
            }
        } else if let item = stores.climbing.projects.first(where: {
            sports.shows($0.project.scale.isBouldering ? .bouldering : .ropeClimbing) && (0...7).contains($0.progress.daysLeft ?? -1)
        }), let reset = item.project.resetsOn {
            AtlasSection("Coming up") {
                NavigationLink { ProjectShelf(stores: stores) } label: { AtlasRow(item.project.name, detail: "The wall is reset on \(reset.formatted(.dateTime.month().day()))", value: left(item.progress.daysLeft ?? 0), opens: true) }.buttonStyle(PressStyle())
            }
        }
    }
}
