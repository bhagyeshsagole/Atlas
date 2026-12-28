import SwiftUI

/// What the chat opens with: the day so far, everything that can be logged with a tap, and questions that Atlas has data for.
struct ChatHome: View {
    let stores: AthleteStores
    let isFull: Bool
    let pick: (LogKind) -> Void
    let addPhoto: (PhotoSource) -> Void
    let open: (DayForm) -> Void
    let `continue`: (AskThread) -> Void
    let showHistory: () -> Void
    let showChoices: () -> Void
    @State private var questions: [String] = []
    @State private var meals: [MealMemory.Item] = []
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric private var side = 84.0

    private var ask: AskStore { stores.ask }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
            head
            LogTiles(pick: pick, addPhoto: addPhoto, more: { open(.write) })
            again
            if !questions.isEmpty {
                AtlasSection("Or ask") {
                    VStack(spacing: 0) { ForEach(isFull ? questions : Array(questions.prefix(3)), id: \.self) { question in Button { ask.ask(question) } label: { AtlasRow(question) }.buttonStyle(PressStyle()) } }
                }
            }
            if isFull { more } else if let last = ask.past.threads.first {
                Button { `continue`(last) } label: { AtlasRow("Go on with the last conversation", detail: last.title.isEmpty ? "A photo" : last.title, opens: true) }.buttonStyle(PressStyle()).accessibilityIdentifier("ask.continue")
            }
        }
        .task(id: stores.history.revision) { questions = ask.suggestions }
        .task(id: stores.fuel.meals.count) { meals = ask.usualMeals(3) }
    }

    private var head: some View {
        HStack(spacing: AtlasDesign.Space.inset) {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.hair) {
                Text("What should I log?").font(.title2).accessibilityAddTraits(.isHeader)
                if let shape = stores.days.today.value { Text(shape.words(taps: false)).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let shape = stores.days.today.value, !type.isAccessibilitySize {
                DotView(picture: .day(shape, body: stores.days.body.value, palette: Look.shared.palette)).frame(width: side, height: side).accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var again: some View {
        if !meals.isEmpty {
            AtlasSection("Log again") {
                ChipFlow {
                    ForEach(meals) { meal in
                        Button("\(meal.name.capitalizedFirst), \(meal.kcal ?? 0) kcal") {
                            ask.repeatMeal(meal)
                            HapticPlayer.shared.play(.confirm)
                        }
                    }
                }
                .buttonStyle(ChipStyle())
            }
        }
    }

    @ViewBuilder private var more: some View {
        let threads = ask.past.threads
        if !threads.isEmpty {
            AtlasSection("Earlier conversations") {
                VStack(spacing: 0) { ForEach(threads.prefix(3)) { thread in Button { `continue`(thread) } label: { AtlasRow(thread.title.isEmpty ? "A photo" : thread.title, detail: Words.day(thread.changed), opens: true) }.buttonStyle(PressStyle()) } }
            } more: { Button("All", action: showHistory) }
        }
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            Button(action: showChoices) { AtlasRow("What Atlas may send", value: sends, opens: true) }.buttonStyle(PressStyle()).accessibilityIdentifier("ask.choices")
            Text("Answers come from Claude, an AI service made by Anthropic. They can be wrong, so check what matters to you.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    private var sends: String {
        let on = [ask.askingAllowed != nil, ask.healthAllowed != nil, ask.profileAllowed != nil].count(where: \.self)
        return on == 0 ? "Nothing" : "\(on) of 3 on"
    }
}

/// Everything that can be logged, each with the sign and the color of its part of the day.
struct LogTiles: View {
    let pick: (LogKind) -> Void
    let addPhoto: (PhotoSource) -> Void
    let more: () -> Void
    @Environment(\.dynamicTypeSize) private var type
    @ScaledMetric private var side = 52.0

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: AtlasDesign.Space.tight, alignment: .top), count: type.isAccessibilitySize ? 2 : 4), spacing: AtlasDesign.Space.inset) {
            kind(.food)
            Menu { PhotoButtons(choose: addPhoto) } label: { tile("Photo", "camera", .energy) }.accessibilityIdentifier("ask.tile.photo")
            ForEach([LogKind.workout, .drink, .sleep, .weight, .journal]) { kind($0) }
            Button(action: more) { tile("Forms", "square.and.pencil", .goalStep) }.accessibilityIdentifier("ask.tile.forms")
        }
        .buttonStyle(PressStyle())
    }

    private func kind(_ kind: LogKind) -> some View {
        Button { pick(kind) } label: { tile(kind.title, kind.symbol, kind.role) }.accessibilityLabel("Log \(kind.title.lowercased())").accessibilityIdentifier("ask.tile.\(kind.rawValue)")
    }

    private func tile(_ title: String, _ symbol: String, _ role: DotRole) -> some View {
        VStack(spacing: 6) {
            PartBadge(role: role, symbol: symbol, size: min(side, 84))
            Text(title).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(AtlasDesign.Ink.primary)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}
