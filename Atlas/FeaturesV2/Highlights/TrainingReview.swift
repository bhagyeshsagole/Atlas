import SwiftUI

struct TrainingReview: View {
    let stores: AthleteStores
    var now = Date.now
    @State private var year = false
    @State private var offset = 0
    @Namespace private var zoom
    private var span: DateInterval? {
        let unit = year ? Calendar.Component.year : .month
        guard let date = Calendar.current.date(byAdding: unit, value: offset, to: now) else { return nil }
        return Calendar.current.dateInterval(of: unit, for: date)
    }
    var body: some View {
        AtlasPage {
            if !stores.highlights.on.contains(.wrapped) {
                EmptyPicture(picture: .days([], in: DateInterval(start: now, duration: 86_400 * 364), palette: Look.shared.palette), sentence: "See a month or a year of training as one picture.", action: stores.sharing.scope.canEdit ? "Turn on the review" : nil) { stores.highlights.set(.wrapped, on: true) }
            } else if let span {
                VStack(spacing: AtlasDesign.Space.tight) {
                    Picker("Period", selection: $year) {
                        Text("Month").tag(false)
                        Text("Year").tag(true)
                    }.pickerStyle(.segmented).onChange(of: year) { offset = 0 }
                    HStack {
                        Button("Earlier", systemImage: "chevron.backward") { offset -= 1 }.disabled(offset <= -50)
                        Spacer()
                        Text(year ? span.start.formatted(.dateTime.year()) : span.start.formatted(.dateTime.month(.wide).year())).font(.headline)
                        Spacer()
                        Button("Later", systemImage: "chevron.forward") { offset += 1 }.disabled(offset >= 0)
                    }
                    .labelStyle(TapIcon()).buttonStyle(PressStyle())
                }
                let facts = stores.history.current.facts.filter { $0.date >= span.start && $0.date < span.end }.sorted { $0.date > $1.date }
                AthleteState(state: stores.highlights.wrapped(span), name: "review", retry: { await stores.history.load(everything: true) }) { summary in
                    PageLead(picture: .days(facts.map(\.date), in: span, palette: Look.shared.palette), meaning: "\(summary.days) training days", figure: Words.tenth(summary.hours), note: "hours", sentence: "\(TrendWords.count(summary.sessions, "session", "sessions")) on \(TrendWords.count(summary.days, "day", "days")).")
                    NavigationLink {
                        ReviewDeck(summary: summary, days: facts.map(\.date), compare: stores.highlights.on.contains(.comparisons))
                            .navigationTransition(.zoom(sourceID: "review", in: zoom))
                    } label: { Text("Play the review").matchedTransitionSource(id: "review", in: zoom) }.buttonStyle(AtlasActionStyle(emphasis: .primary))
                    VStack(spacing: 0) {
                        if let change = summary.change {
                            AtlasRow("Compared with before", detail: "The \(Calendar.current.dateComponents([.day], from: span.start, to: span.end).day ?? 0) days earlier", value: "\(abs(change).formatted(.percent.precision(.fractionLength(0)))) \(change >= 0 ? "more" : "less")")
                        }
                        if let longest = summary.longest {
                            AtlasRow("Longest session", detail: longest.date.formatted(.dateTime.weekday(.wide).month(.wide).day()), value: Words.minutes(Int(longest.minutes.rounded())))
                        }
                        if let hour = summary.usualHour, let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: span.start) {
                            AtlasRow("Usual start", value: "Around \(date.formatted(date: .omitted, time: .shortened))")
                        }
                    }
                    AtlasSection("Sessions") {
                        LazyVStack(spacing: 0) {
                            ForEach(facts) { fact in AtlasRow(fact.discipline.rawValue.athleteTitle, detail: WorkoutLook.when(fact.date), value: Words.minutes(Int(fact.minutes.rounded()))) }
                        }
                    }
                } empty: {
                    EmptyPicture(picture: .days([], in: span, palette: Look.shared.palette), sentence: "Log a session with a duration to see this review.")
                }
            }
        }
        .navigationTitle("Training review").navigationBarTitleDisplayMode(.inline)
        .task { if stores.highlights.on.contains(.wrapped) { await stores.history.load(everything: true) } }
    }
}

extension DotPicture {
    /// The days of a month or a year as columns of seven. Training days are full.
    static func days(_ dates: [Date], in span: DateInterval, calendar: Calendar = .current, palette: DotPalette) -> DotPicture {
        let first = calendar.startOfDay(for: span.start), count = max(calendar.dateComponents([.day], from: first, to: span.end).day ?? 0, 28)
        let trained = Set(dates.compactMap { calendar.dateComponents([.day], from: first, to: calendar.startOfDay(for: $0)).day }), skip = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return grid(columns: (count + skip + 6) / 7, rows: 7, palette: palette) { x, y in
            let day = x * 7 + y - skip
            return (0..<count).contains(day) ? Cell(.training, lit: trained.contains(day) ? 1 : 0, part: day + 1) : nil
        }
    }
}

struct ReviewDeck: View {
    let summary: Wrapped
    var days: [Date] = []
    let compare: Bool
    @State private var index = 0
    @State private var goesOn = true
    @State private var paused = false
    @GestureState private var held = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    private enum Page { case hours, sports, best, comparison, finish }
    private var pages: [Page] {
        [.hours, .sports] + (summary.bestWeek == nil ? [] : [.best]) + (compare && !summary.comparisons.isEmpty ? [.comparison] : []) + [.finish]
    }
    var body: some View {
        let policy = MotionBudgetPolicy.current(reduceMotion: reduced)
        let manual = policy.level == .still || spoken
        let playing = !manual && !paused && !held && phase == .active && index < pages.count - 1
        VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
            HStack(spacing: 6) {
                ForEach(pages.indices, id: \.self) { place in Capsule().fill(AtlasDesign.Ink.primary.opacity(place <= index ? 1 : 0.18)).frame(height: 4) }
            }
            .accessibilityElement().accessibilityLabel("Page \(index + 1) of \(pages.count)")
            ScrollView {
                page.frame(maxWidth: .infinity, alignment: .leading)
                    .id(index).transition(manual ? .opacity : .asymmetric(insertion: .offset(x: goesOn ? 40 : -40), removal: .offset(x: goesOn ? -40 : 40)).combined(with: .opacity))
            }
            .scrollBounceBehavior(.basedOnSize)
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 0).updating($held) { _, state, _ in state = true }.onEnded { drag in
                if abs(drag.translation.height) < 20 { move(drag.translation.width > 30 ? -1 : 1) }
            })
            // Three words beside each other don't fit the largest text, so they stand below each other there.
            let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
            row {
                Button("Back") { move(-1) }.buttonStyle(ChipStyle()).disabled(index == 0)
                if !type.isAccessibilitySize { Spacer() }
                if !manual && index < pages.count - 1 { Button(paused ? "Play" : "Pause") { paused.toggle() }.buttonStyle(ChipStyle()) }
                if !type.isAccessibilitySize { Spacer() }
                Button(index == pages.count - 1 ? "Done" : "Next") {
                    if index == pages.count - 1 { dismiss() } else { move(1) }
                }.buttonStyle(ChipStyle(isOn: true))
            }
        }
        .padding(AtlasDesign.Space.gutter).foregroundStyle(AtlasDesign.Ink.primary).atlasRoom()
        .task(id: playing ? index : -1) {
            guard playing else { return }
            do { try await Task.sleep(for: .seconds(6)); move(1, manual: false) } catch { return }
        }
    }

    @ViewBuilder private var page: some View {
        let palette = Look.shared.palette
        switch pages[index] {
        case .hours:
            VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
                PageLead(picture: .legs(summary.sports.map(\.hours), palette: palette), meaning: "Your sports by time", figure: Words.tenth(summary.hours), note: "hours", sentence: "That’s how long you trained.")
                VStack(spacing: 0) { ForEach(summary.sports) { sport in AtlasRow(sport.discipline.rawValue.athleteTitle, value: "\(Words.tenth(sport.hours)) h") } }
            }
        case .sports:
            PageLead(picture: .days(days, in: summary.period, palette: palette), meaning: "Your training days", figure: summary.sessions.formatted(), note: summary.sessions == 1 ? "session" : "sessions", sentence: summary.longest.map { "The longest was \(Words.minutes(Int($0.minutes.rounded()))), on \($0.date.formatted(.dateTime.month(.wide).day()))." })
        case .best:
            if let best = summary.bestWeek {
                PageLead(picture: .days(days.filter { $0 >= best.start && $0 < best.start.addingTimeInterval(7 * 86_400) }, in: summary.period, palette: palette), meaning: "Your busiest week", figure: Words.tenth(best.hours), note: "hours", sentence: "Your busiest week began on \(best.start.formatted(.dateTime.month(.wide).day())).")
            }
        case .comparison:
            if let value = summary.comparisons.first { ComparisonLabel(value: value) }
        case .finish:
            VStack(alignment: .leading, spacing: AtlasDesign.Space.group) {
                PageLead(picture: .days(days, in: summary.period, palette: palette), meaning: "Your training days", figure: summary.days.formatted(), note: summary.days == 1 ? "training day" : "training days", sentence: "\(summary.period.start.formatted(.dateTime.month(.wide).day())) to \(summary.period.end.addingTimeInterval(-1).formatted(.dateTime.month(.wide).day().year()))")
                AtlasRing(diameter: 56)
            }
        }
    }

    private func move(_ amount: Int, manual: Bool = true) {
        guard pages.indices.contains(index + amount) else { return }
        goesOn = amount > 0
        withAnimation(MotionBudgetPolicy.current(reduceMotion: reduced).level == .still || spoken ? .linear(duration: 0.15) : .easeOut(duration: 0.3)) { index += amount }
        if manual { HapticPlayer.shared.play(index == pages.count - 1 ? .achievement : .tick) }
    }
}
