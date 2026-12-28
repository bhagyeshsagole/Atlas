import SwiftUI

/// The first conversation. Atlas says what it does and asks only for what it doesn't know yet. Every answer stays on the phone or in the account, and nothing here goes to the assistant.
struct AskIntro: View {
    let stores: AthleteStores
    @State private var steps: [AskIntroStep] = []
    @State private var at = 0
    /// What the person answered, by step.
    @State private var said: [AskIntroStep: String] = [:]
    @State private var sports: Set<Discipline> = []
    @State private var goal: GoalStart.First?
    @State private var year = ""
    @State private var height = ""
    @State private var weight = ""
    @Environment(\.dismiss) private var dismiss

    private var ask: AskStore { stores.ask }
    private var preferences: PreferenceStore { stores.preferences }
    private var unit: MassUnit { stores.strength.unit }
    private let choices: [Discipline] = [.lifting, .running, .bouldering, .ropeClimbing, .swimming, .cycling]

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                    HStack(alignment: .top, spacing: AtlasDesign.Space.related) {
                        AtlasRing(diameter: 34)
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
                            Text("Hi, I’m Atlas.").font(.title2).accessibilityAddTraits(.isHeader)
                            Text("Tell me what you ate, drank or trained, and I log it. Ask me something, and I answer from your own numbers and show them.").font(.body)
                            Text(steps.count > 1 ? "First a few questions, so that what I show fits you. You can skip any of them." : "I need one answer before we start.").font(.body)
                        }
                    }
                    ForEach(Array(steps.prefix(at + 1).enumerated()), id: \.element) { index, step in
                        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                            Text(question(step)).font(.title3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                            if index < at { SaidBubble(text: said[step] ?? "Skip") } else { form(step) }
                        }
                        .padding(.top, AtlasDesign.Space.related).id(step)
                    }
                }
                .padding(.horizontal, AtlasDesign.Space.gutter).padding(.top, AtlasDesign.Space.tight).padding(.bottom, AtlasDesign.Space.breakBetweenSections)
                .frame(maxWidth: AtlasDesign.Layout.readingWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: at) { _, at in
                guard steps.indices.contains(at) else { return }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    withAnimation(.smooth(duration: 0.3)) { reader.scrollTo(steps[at], anchor: .top) }
                }
            }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .atlasRoom()
        .navigationTitle("Atlas").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            ToolbarItem(placement: .primaryAction) { Button("Skip all") { ask.finishIntroduction() }.accessibilityIdentifier("intro.skip") }
        }
        .onAppear(perform: start)
    }

    private func start() {
        guard steps.isEmpty else { return }
        let person = preferences.current
        steps = AskIntroStep.needed(hasSports: stores.today.disciplines != .all, hasGoal: !stores.goals.plans.isEmpty || ask.aim != nil,
                                    knowsPerson: person.sex != nil && person.birthYear != nil && person.heightCm != nil && !stores.fuel.weighings.isEmpty)
        showPerson()
    }

    private func question(_ step: AskIntroStep) -> String {
        switch step {
        case .sports: "What do you train?"
        case .aim: "What do you want to get better at?"
        case .about: "What should I know about you?"
        case .sending: "What may I send to answer you?"
        }
    }

    private func next(_ answer: String?) {
        said[steps[at]] = answer
        HapticPlayer.shared.play(.tick)
        guard at + 1 < steps.count else { ask.finishIntroduction(); return }
        withAnimation(.smooth(duration: 0.24)) { at += 1 }
    }

    // MARK: - The answers

    @ViewBuilder private func form(_ step: AskIntroStep) -> some View {
        switch step {
        case .sports:
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                ChipFlow { ForEach(choices) { sport in Button(sport.displayTitle) { if !sports.insert(sport).inserted { sports.remove(sport) } }.buttonStyle(ChipStyle(isOn: sports.contains(sport))) } }
                buttons("Continue", isReady: !sports.isEmpty) {
                    // The chosen ones go on first, because the last sport can't be turned off.
                    for sport in sports { stores.today.set(sport, on: true) }
                    for sport in Discipline.allCases where !sports.contains(sport) { stores.today.set(sport, on: false) }
                    next(choices.filter(sports.contains).map { $0.displayTitle.lowercased() }.formatted(.list(type: .and)).capitalizedFirst)
                }
            }
        case .aim:
            VStack(alignment: .leading, spacing: 0) {
                ForEach(GoalStart.First.allCases) { first in
                    Button { goal = first } label: { AtlasRow(first.title, detail: first.detail, opens: true) { PartBadge(role: first.role, symbol: first.symbol) } }.buttonStyle(PressStyle())
                }
                buttons(nil) {}.padding(.top, AtlasDesign.Space.inset)
            }
            .sheet(item: $goal) { first in
                GoalStart(stores: stores, first: first) { _ in }
                    .presentationBackground { AtlasRoom(isCalm: true) }
                    .onDisappear {
                        // Closing the plan without starting it still says what the person is after.
                        ask.aim = first == .weight ? "change their weight" : first.title.lowercasedFirst
                        next(first.title)
                    }
            }
        case .about: about
        case .sending: sending
        }
    }

    /// The main button of a step and the way past it.
    private func buttons(_ title: String?, isReady: Bool = true, run: @escaping () -> Void) -> some View {
        VStack(spacing: AtlasDesign.Space.tight) {
            if let title { Button(title, action: run).buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(!isReady).accessibilityIdentifier("intro.continue") }
            Button("Skip this") { next(nil) }.buttonStyle(AtlasActionStyle(emphasis: .secondary)).accessibilityIdentifier("intro.next")
        }
    }

    // MARK: - About the person

    private var isYearWrong: Bool { !year.trimmed.isEmpty && ProfileInput.birthYear(year) == nil }
    private var isHeightWrong: Bool { !height.trimmed.isEmpty && ProfileInput.heightCm(height) == nil }
    private var isWeightWrong: Bool { !weight.trimmed.isEmpty && ProfileInput.weightKg(weight, unit: unit.rawValue) == nil }

    private var about: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            if HealthKitService.shared.isAvailable, preferences.current.sex == nil || preferences.current.birthYear == nil || preferences.current.heightCm == nil {
                HealthFill(stores: stores, title: "Fill in from Apple Health", done: showPerson)
            }
            VStack(spacing: 0) {
                row { LabeledContent("Sex") { SexPicker(preferences: preferences).pickerStyle(.menu).labelsHidden() } }
                row { SettingField(title: "Year of birth", hint: "2001", text: $year, keys: .numberPad, problem: isYearWrong ? "Enter a year with four digits." : nil) }
                row { SettingField(title: "Height", hint: "175 or 5'9\"", text: $height, unit: "cm", keys: .numbersAndPunctuation, problem: isHeightWrong ? "Enter centimeters, or feet and inches such as 5'9\"." : nil) }
                row { SettingField(title: "Weight", hint: unit == .kg ? "70" : "155", text: $weight, unit: unit.rawValue, problem: isWeightWrong ? "Check your weight and its unit." : nil) }
            }
            Text("This sets safe limits for weight goals, your rankings and the colors of the app. Friends never see it.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            buttons("Continue", isReady: !isYearWrong && !isHeightWrong && !isWeightWrong, run: savePerson)
        }
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        content().padding(.vertical, AtlasDesign.Space.related).frame(minHeight: 48).overlay(alignment: .bottom) { Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5) }
    }

    private func showPerson() {
        let person = preferences.current
        if year.isEmpty { year = person.birthYear.map(String.init) ?? "" }
        if height.isEmpty { height = person.heightCm.map { MealNumbers.text($0) } ?? "" }
        if weight.isEmpty { weight = stores.fuel.weighings.last.map { ProfileInput.weight($0.kg, unit: unit.rawValue) } ?? "" }
    }

    private func savePerson() {
        preferences.change { person in
            person.birthYear = ProfileInput.birthYear(year) ?? person.birthYear
            person.heightCm = ProfileInput.heightCm(height) ?? person.heightCm
        }
        let last = stores.fuel.weighings.last?.kg
        if let kg = ProfileInput.weightKg(weight, unit: unit.rawValue, current: last), kg != last { stores.fuel.logWeight(kg: kg) }
        let person = preferences.current
        let known = [person.sex.map { $0.rawValue.capitalizedFirst }, person.birthYear.map { "born in \(String($0))" }, person.heightCm.map { "\(Words.whole($0)) cm" }, weight.trimmed.isEmpty ? nil : "\(weight.trimmed) \(unit.rawValue)"].compactMap(\.self)
        next(known.isEmpty ? nil : known.joined(separator: ", ").capitalizedFirst)
    }

    // MARK: - What may be sent

    private var sending: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            Text("I work with Claude, an AI service made by Anthropic. It gets your message, a meal photo you add, and only the numbers an answer needs. It never gets your name or email address. Everything starts off, and you can change it at any time.").font(.body)
            VStack(spacing: 0) {
                row { SettingToggle("Training and food", detail: "Needed for questions, photos and longer entries", isOn: Binding { ask.askingAllowed != nil } set: { ask.allow(asking: $0) }).accessibilityIdentifier("intro.ask") }
                row { SettingToggle("Sleep and body data", detail: "Sleep, HRV, pulse, breathing, weight and workouts from Apple Health", isOn: Binding { ask.healthAllowed != nil } set: { ask.allow(health: $0) }).disabled(ask.askingAllowed == nil).accessibilityIdentifier("intro.health") }
                row { SettingToggle("About you", detail: "Sex, year of birth, height, sports and what you want to get better at", isOn: Binding { ask.profileAllowed != nil } set: { ask.allow(profile: $0) }).disabled(ask.askingAllowed == nil).accessibilityIdentifier("intro.profile") }
                if stores.recovery.readsStrap { row { StrapUseToggle(stores: stores, use: .ask) } }
            }
            Text("Without any of it, you can still log with forms and short entries such as “water 500 ml”. Those are read on this phone.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
            Button("Start logging") { next("Done") }.buttonStyle(AtlasActionStyle(emphasis: .primary)).accessibilityIdentifier("intro.done")
        }
    }
}
