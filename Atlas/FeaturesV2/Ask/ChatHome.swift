import SwiftUI

/// What the chat opens with: the day so far, everything that can be logged with a tap, the ways into a session, and questions that Atlas has data for.
struct ChatHome: View {
    let stores: AthleteStores
    let isFull: Bool
    let pick: (ChatCommand) -> Void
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
            train
            again
            if !questions.isEmpty {
                AtlasSection("Ask about your own numbers") {
                    boxes(tall: 0.62) { ForEach(isFull ? questions : Array(questions.prefix(2)), id: \.self) { question in Button { ask.ask(question) } label: { QuestionBox(question: question) }.buttonStyle(PressStyle()) } }
                }
            }
            earlier
            if isFull { choices }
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

    /// The two ways into a session that isn't written yet.
    private var train: some View {
        AtlasSection("Train") {
            boxes(tall: 0.62) {
                ForEach([ChatCommand.routine, .session]) { command in
                    Button { pick(command) } label: {
                        SquareBox(command.title, symbol: command.symbol, role: command.role) { Text(command.detail).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
                    }
                    .buttonStyle(PressStyle()).accessibilityIdentifier("ask.train.\(command.rawValue)")
                }
            }
        }
    }

    private func boxes(tall: Double, @ViewBuilder _ content: () -> some View) -> some View { SquareGrid(columns: type.isAccessibilitySize ? 1 : 2, tall: tall) { content() } }

    @ViewBuilder private var earlier: some View {
        let threads = ask.past.threads
        if !threads.isEmpty {
            AtlasBox(isFull ? "Earlier conversations" : "Go on where you left off") {
                RowStack {
                    ForEach(threads.prefix(isFull ? 3 : 1)) { thread in
                        Button { `continue`(thread) } label: { ThreadRow(stores: stores, thread: thread) }.buttonStyle(PressStyle()).accessibilityIdentifier(thread.id == threads.first?.id ? "ask.continue" : "")
                    }
                }
            } more: { if isFull { Button("All", action: showHistory) } }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.related) {
            AtlasPanel { RowStack { Button(action: showChoices) { AtlasRow("What Atlas may send", value: sends, opens: true) }.buttonStyle(PressStyle()).accessibilityIdentifier("ask.choices") }.padding(.vertical, -AtlasDesign.Space.tight) }
            Text("Answers come from Claude, an AI service made by Anthropic. They can be wrong, so check what matters to you.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    private var sends: String {
        let on = [ask.askingAllowed != nil, ask.healthAllowed != nil, ask.profileAllowed != nil].count(where: \.self)
        return on == 0 ? "Nothing" : "\(on) of 3 on"
    }
}

/// A question that the log can answer, with the sign of what it is about.
private struct QuestionBox: View {
    let question: String
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    var body: some View {
        let topic = AskMetric(in: question), shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            PartBadge(role: topic?.role ?? (question.contains("goal") ? .goalStep : .training), symbol: topic?.symbol ?? (question.contains("goal") ? "flag" : "dumbbell"), size: 28)
            Text(question).font(.subheadline.weight(.medium)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
        }
        .padding(AtlasDesign.Space.inset).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(AtlasDesign.Ink.primary)
        .background(isOpaque ? AtlasDesign.Paper.solid : AtlasDesign.Paper.sheet(0.45), in: shape).overlay { shape.strokeBorder(isOpaque ? AtlasDesign.Ink.rule : AtlasDesign.Paper.white(0.7)) }
        .contentShape(shape)
    }
}

/// An earlier conversation: what it was about, when, and how it ended.
struct ThreadRow: View {
    let stores: AthleteStores
    let thread: AskThread
    /// Under a heading with the day, the time is enough.
    var isUnderDay = false

    var body: some View {
        let last = thread.turns.last, sign = sign(last)
        AtlasRow(thread.title.isEmpty ? "A photo" : thread.title, detail: [isUnderDay ? Words.time(thread.changed) : Words.day(thread.changed), last.flatMap(ending)].compactMap(\.self).joined(separator: ": "), opens: true) {
            PartBadge(role: sign.role, symbol: sign.symbol)
        }
        .lineLimit(2)
    }

    private func sign(_ answer: AskAnswer?) -> (role: DotRole, symbol: String) {
        if answer?.routine != nil { return (.training, "list.bullet.clipboard") }
        if let kind = answer?.entries.first?.kind { return (kind.role, kind.symbol) }
        if let topic = AskMetric(in: thread.title) { return (topic.role, topic.symbol) }
        return (.goalStep, "text.bubble")
    }

    private func ending(_ answer: AskAnswer) -> String? {
        if let routine = answer.routine { return routine.title }
        if !answer.entries.isEmpty { return answer.entries.map { AskWords.title($0) }.joined(separator: ", ") }
        let words = answer.pieces.map { piece in switch piece { case .text(let words): words; case .fact(let fact): stores.ask.text(fact); case .day(let day): day.formatted(.dateTime.weekday(.wide)) } }.joined()
        return words.isEmpty ? nil : words
    }
}

/// Everything that can be logged, each with the sign and the color of its part of the day.
struct LogTiles: View {
    let pick: (ChatCommand) -> Void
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
        Button { pick(ChatCommand(kind)) } label: { tile(kind.title, kind.symbol, kind.role) }.accessibilityLabel("Log \(kind.title.lowercased())").accessibilityIdentifier("ask.tile.\(kind.rawValue)")
    }

    private func tile(_ title: String, _ symbol: String, _ role: DotRole) -> some View {
        VStack(spacing: 6) {
            PartBadge(role: role, symbol: symbol, size: min(side, 84))
            Text(title).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(AtlasDesign.Ink.primary)
        }
        .frame(maxWidth: .infinity).contentShape(Rectangle())
    }
}
