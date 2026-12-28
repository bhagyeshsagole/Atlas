import SwiftUI

/// What the person wrote, on the right.
struct SaidBubble: View {
    let text: String
    var photo: Data?

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let photo, let image = UIImage(data: photo) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 132, height: 132).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous)).accessibilityLabel("Your photo")
            }
            if !text.isEmpty || photo == nil {
                Text(text.isEmpty ? "A photo" : text).padding(.horizontal, 14).padding(.vertical, 9)
                    .background(AtlasDesign.Paper.white(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.leading, AtlasDesign.Space.breakBetweenSections).frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }
}

/// A question, what Atlas says and shows, and the numbers behind it.
struct AnswerView: View {
    let stores: AthleteStores
    let answer: AskAnswer
    /// Only the newest answer offers questions to go on with.
    var isLast = false
    let open: (DayForm) -> Void
    @State private var showsNumbers = false

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            SaidBubble(text: answer.question, photo: stores.ask.photos[answer.id])
            if let plan = answer.routine { RoutineCard(stores: stores, answer: answer, plan: plan) } else if answer.entries.isEmpty { reply } else {
                if !answer.pieces.isEmpty { sentence }
                EntriesView(stores: stores, answer: answer, open: open)
            }
            ForEach(answer.missing, id: \.self) { MissingRow(stores: stores, missing: $0, open: open) }
            if isLast { next }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var reply: some View {
        if answer.pieces.isEmpty {
            if !answer.facts.isEmpty { Text("I couldn’t write a reliable sentence. These are the numbers I read.").font(.title3) } else if answer.missing.isEmpty { Text("I couldn’t write a reliable answer.").font(.title3) }
        } else { sentence }
        if answer.isGeneral == true { Text("General knowledge from Claude. It isn’t about your log.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        if answer.facts.isEmpty, !answer.pictures.isEmpty { Text("From your log").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).padding(.bottom, -8) }
        ForEach(answer.pictures) { AnswerPicture(stores: stores, picture: $0) }
        if !answer.facts.isEmpty {
            let isOpen = showsNumbers || answer.pictures.isEmpty
            VStack(alignment: .leading, spacing: 0) {
                if !answer.pictures.isEmpty {
                    Button(showsNumbers ? "Hide the numbers" : "Show the numbers") { withAnimation(.smooth(duration: 0.24)) { showsNumbers.toggle() } }
                        .font(.subheadline.weight(.medium)).foregroundStyle(AtlasDesign.Ink.link).buttonStyle(WordsStyle()).accessibilityIdentifier("ask.numbers")
                }
                if isOpen { ForEach(answer.facts) { FactRow(stores: stores, fact: $0) } }
            }
        }
    }

    private var sentence: some View { words.font(.title3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }

    private var words: Text {
        answer.pieces.reduce(Text("")) { text, piece in
            switch piece {
            case .text(let words): Text("\(text)\(words)")
            case .fact(let fact): Text("\(text)\(Text(stores.ask.text(fact)).fontWeight(.semibold))")
            case .day(let day): Text("\(text)\(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))")
            }
        }
    }

    @ViewBuilder private var next: some View {
        let questions = AskNext.after(answer)
        if !questions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(questions, id: \.self) { question in Button(question) { if answer.routine == nil { stores.ask.ask(question) } else { stores.ask.say(AskMessage(text: question)) } }.buttonStyle(ChipStyle()) }
            }
        }
    }
}

/// One number of an answer. It opens the page where it comes from.
private struct FactRow: View {
    let stores: AthleteStores
    let fact: AskFact

    var body: some View {
        let detail = fact.days.map(AskWords.days)
        let value = (fact.direction == .less ? "−" : fact.direction == .more ? "+" : "") + stores.ask.text(fact)
        if let place { NavigationLink { place } label: { AtlasRow(AskWords.name(fact), detail: detail, value: value, opens: true) }.buttonStyle(PressStyle()) } else { AtlasRow(AskWords.name(fact), detail: detail, value: value) }
    }

    private var place: AnyView? {
        switch fact.subject {
        case .metric(let metric):
            switch metric {
            case .sleep: AnyView(SleepPage(stores: stores))
            case .hrv, .restingPulse, .breathing: AnyView(RecoveryPage(stores: stores))
            case .weight: AnyView(WeightPage(stores: stores))
            case .strain, .strapRecovery: AnyView(StrapDayPage(stores: stores, day: fact.days?.end ?? .now))
            case .energy, .protein: AnyView(NutritionView())
            case .water, .caffeine: nil
            case .sets, .lifted: AnyView(MuscleWeekPage(stores: stores))
            case .workouts, .trainingMinutes, .load, .distance, .climbs: AnyView(TrainingWeek(stores: stores))
            }
        case .exercise(let id, _): AnyView(LiftProgress(stores: stores, id: id))
        case .goal(let id, _): stores.goals.plans.first { $0.id == id }.map { plan in AnyView(AtlasPage { GoalPage(stores: stores, plan: plan) }.navigationTitle(GoalWords.name(plan, stores)).navigationBarTitleDisplayMode(.inline)) }
        case .workout, .target: nil
        }
    }
}

private struct MissingRow: View {
    let stores: AthleteStores
    let missing: AskAnswer.Missing
    let open: (DayForm) -> Void
    @State private var asks = false
    @Environment(\.startSession) private var start

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AskWords.missing(missing)).font(isMain ? .title3 : .subheadline).foregroundStyle(isMain ? AtlasDesign.Ink.primary : AtlasDesign.Ink.secondary).fixedSize(horizontal: false, vertical: true)
            switch missing {
            case .healthNotShared: Button("Choose what I may read") { asks = true }.buttonStyle(ChipStyle())
            case .noEntries(.sleep): Button("Type in a night") { open(.night(.now)) }.buttonStyle(ChipStyle())
            case .noEntries(.weight): Button("Weigh in") { open(.weight(.now)) }.buttonStyle(ChipStyle())
            case .noEntries(.energy), .noEntries(.protein): Button("Log a meal") { open(.meal(.now)) }.buttonStyle(ChipStyle())
            case .noRoutine: Button("Start an empty session") { start(WorkoutLoggerService.open()) }.buttonStyle(ChipStyle())
            case .nothingToLog(let kind): Button("Fill in a form") { open(kind?.form ?? .write) }.buttonStyle(ChipStyle())
            default: EmptyView()
            }
        }
        .sheet(isPresented: $asks) { NavigationStack { AskChoices(stores: stores) }.tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) } }
    }

    /// The whole answer, not a note beside one.
    private var isMain: Bool { switch missing { case .nothingToLog, .noRoutine: true; default: false } }
}

extension LogKind {
    /// The form for people who would rather fill in fields.
    var form: DayForm {
        switch self {
        case .food: .meal(.now)
        case .workout: .finished(.now)
        case .drink: .intake(.water, .now)
        case .sleep: .night(.now)
        case .weight: .weight(.now)
        case .journal: .journal(.now)
        }
    }
}
