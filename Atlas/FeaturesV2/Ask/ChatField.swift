import PhotosUI
import SwiftUI

/// What is being written: words, the command someone picked and a photo.
struct ChatDraft: Equatable {
    var text = ""
    var command: ChatCommand?
    var photo: Data?
    var isEmpty: Bool { text.trimmed.isEmpty && photo == nil && command != .routine }
    var message: AskMessage { AskMessage(text: text, kind: command?.kind ?? (photo == nil ? nil : .food), photo: photo, isRoutine: command == .routine) }
}

/// The line at the bottom. A slash or the plus picks what to log, and one-tap entries for that stand above it.
struct ChatField: View {
    let stores: AthleteStores
    @Binding var draft: ChatDraft
    @FocusState.Binding var isTyping: Bool
    let addPhoto: (PhotoSource) -> Void
    let open: (DayForm) -> Void
    /// Picks a command. The ones that open something else leave the field alone.
    let pick: (ChatCommand) -> Void
    let send: () -> Void
    @State private var facts = ChatIdeas.Facts()
    @State private var turn = IdeaTurn()
    @Environment(\.dynamicTypeSize) private var type

    private var ideas: [String] {
        switch draft.command {
        // A session on the page can change in words, and an answer leads to the next question.
        case nil: draft.photo != nil ? [] : stores.ask.turns.last.flatMap { $0.routine == nil ? nil : AskNext.after($0) }.flatMap { $0.isEmpty ? nil : $0 } ?? ChatIdeas.all(facts)
        case .routine: ChatIdeas.routines
        case .ask: facts.questions
        case let command?: command.kind.map { ChatIdeas.of($0, facts) } ?? []
        }
    }
    /// The commands for what was typed, while it is one word after a slash.
    private var commands: [ChatCommand]? { ChatCommand.matches(draft.text) }
    /// What the field suggests. The largest text sizes have no room for it.
    private var suggestions: [String] { type.isAccessibilitySize ? [] : ideas }

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            if let commands { CommandList(commands: commands, pick: choose) } else if let command = draft.command { options(command).padding(.top, 10) }
            HStack(alignment: .bottom, spacing: 0) {
                Menu {
                    ForEach(ChatCommand.allCases.filter { $0 != .photo }) { command in Button(command.title, systemImage: command.symbol) { pick(command) } }
                    Divider()
                    PhotoButtons(choose: addPhoto)
                } label: { Label("Add an entry or a photo", systemImage: "plus").labelStyle(TapIcon()).font(.headline) }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityIdentifier("ask.plus")
                VStack(alignment: .leading, spacing: 6) {
                    if draft.command != nil || draft.photo != nil { attached }
                    words
                }
                .padding(.top, draft.command == nil && draft.photo == nil ? 11 : 2).padding(.bottom, 11)
                if draft.isEmpty {
                    DictationButton(text: $draft.text).labelStyle(TapIcon()).font(.headline).buttonStyle(PressStyle()).disabled(stores.ask.isWorking).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                } else {
                    Button("Send", systemImage: "arrow.up", action: submit).labelStyle(TapIcon()).font(.headline).foregroundStyle(AtlasDesign.Ink.onPrimary).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        .background { Circle().fill(AtlasDesign.Ink.primary).padding(4) }
                        .buttonStyle(PressStyle()).disabled(stores.ask.isWorking || commands?.isEmpty == true).accessibilityIdentifier("ask.send")
                }
            }
            .frame(minHeight: 44)
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 8)
        .frame(maxWidth: AtlasDesign.Layout.readingWidth).frame(maxWidth: .infinity)
        .onAppear { facts = stores.ask.ideaFacts }
    }

    // MARK: - The words

    private var words: some View {
        TextField("", text: $draft.text, prompt: Text(suggestions.isEmpty ? "Write" : ""), axis: .vertical)
            .lineLimit(1...5).focused($isTyping).accessibilityIdentifier("ask.text")
            .accessibilityLabel("Message to Atlas").accessibilityHint(suggestions.first.map { "Type a space to use the suggestion: \($0)" } ?? "")
            .overlay(alignment: .leading) {
                if draft.text.isEmpty, !suggestions.isEmpty { Suggestion(ideas: suggestions, turn: turn, showsKey: isTyping, take: take) }
            }
            .onChange(of: draft.text) { old, new in read(old, new) }
    }

    private func read(_ old: String, _ new: String) {
        // Only the first key counts. A space inside a text is a space.
        if old.isEmpty, new == " " { return turn.idea(suggestions).map(take) ?? (draft.text = "") }
        if new.hasSuffix("\n"), let first = ChatCommand.matches(String(new.dropLast()))?.first { return choose(first) }
        if let (command, rest) = ChatCommand.split(new) {
            pick(command)
            draft.text = rest
        }
    }

    /// A command that is only typed so far gets picked. Everything else is sent.
    private func submit() { if let first = commands?.first { choose(first) } else { send() } }

    private func take(_ idea: String) {
        draft.text = idea
        isTyping = true
        HapticPlayer.shared.play(.tick)
    }

    private func choose(_ command: ChatCommand) {
        draft.text = ""
        HapticPlayer.shared.play(.tick)
        pick(command)
    }

    // MARK: - What was picked

    @ViewBuilder private func options(_ command: ChatCommand) -> some View {
        if let kind = command.kind { KindOptions(stores: stores, kind: kind, open: open, done: finish) } else {
            ChipRow {
                switch command {
                case .routine: ForEach(["Push", "Pull", "Legs", "Upper body", "Full body", "Jumps and speed", "Core"], id: \.self) { part in Button(part) { ask("\(part) session") } }
                case .ask: ForEach(facts.questions, id: \.self) { question in Button(question) { finish(); stores.ask.ask(question) } }
                case .photo: PhotoButtons(choose: addPhoto)
                default: EmptyView()
                }
            }
        }
    }

    private func ask(_ session: String) {
        draft.text = session
        send()
    }

    private func finish() {
        draft = ChatDraft()
        isTyping = false
    }

    private var attached: some View {
        HStack(spacing: AtlasDesign.Space.tight) {
            if let photo = draft.photo, let image = UIImage(data: photo) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityLabel("Your photo")
            } else if let command = draft.command {
                Label(command.title, systemImage: command.symbol).font(.subheadline.weight(.medium))
            }
            Button("Remove", systemImage: "xmark") { draft.command = nil; draft.photo = nil }.labelStyle(.iconOnly).font(.footnote.weight(.semibold))
                .frame(minWidth: 32, minHeight: 28).contentShape(Rectangle().inset(by: -8)).buttonStyle(PressStyle())
        }
    }
}

/// Which suggestion stands in the field. Only the suggestion reads it while it is drawn, so a change leaves the glass around it alone.
@MainActor @Observable private final class IdeaTurn {
    var number = 0
    func idea(_ ideas: [String]) -> String? { ideas.isEmpty ? nil : ideas[number % ideas.count] }
}

/// The suggestion behind the cursor, another one every four seconds. The key beside it says how to take it, and a tap on the key does the same.
private struct Suggestion: View {
    let ideas: [String]
    let turn: IdeaTurn
    let showsKey: Bool
    let take: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityVoiceOverEnabled) private var speaks

    var body: some View {
        let idea = turn.idea(ideas) ?? ""
        HStack(spacing: AtlasDesign.Space.tight) {
            // Lighter than written words, so nobody takes it for a text of their own.
            Text(idea).lineLimit(1).foregroundStyle(AtlasDesign.Ink.secondary.opacity(contrast == .increased ? 1 : 0.72))
                .contentTransition(.opacity).animation(isStill ? nil : .smooth(duration: 0.35), value: idea)
                .frame(maxWidth: .infinity, alignment: .leading).allowsHitTesting(false)
            if showsKey {
                Button("space") { take(idea) }
                    .font(.caption.weight(.medium)).foregroundStyle(AtlasDesign.Ink.secondary).padding(.horizontal, 7).padding(.vertical, 3)
                    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(AtlasDesign.Ink.secondary.opacity(0.4)) }
                    .contentShape(Rectangle().inset(by: -12)).buttonStyle(PressStyle()).accessibilityHidden(true)
            }
        }
        // With VoiceOver the first one stays.
        .task(id: ideas) {
            while !Task.isCancelled, !speaks {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                turn.number += 1
            }
        }
    }
}

/// One line of choices above the field. It slides sideways when there are more.
private struct ChipRow<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal) { HStack(spacing: AtlasDesign.Space.tight) { content }.buttonStyle(ChipStyle()).lineLimit(1).fixedSize() }
            .contentMargins(.horizontal, 12, for: .scrollContent).scrollIndicators(.hidden).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Entries that need no writing. A tap saves them.
private struct KindOptions: View {
    let stores: AthleteStores
    let kind: LogKind
    let open: (DayForm) -> Void
    let done: () -> Void
    @State private var meals: [MealMemory.Item] = []

    var body: some View {
        ChipRow {
            switch kind {
            case .food: ForEach(meals) { meal in Button("\(meal.name), \(meal.kcal ?? 0) kcal") { stores.ask.repeatMeal(meal); finish() } }
            case .drink:
                ForEach([250.0, 500], id: \.self) { amount in Button("Water \(Words.whole(amount)) ml") { add(.drink(.water, amount: amount), "Water \(Words.whole(amount)) ml") } }
                Button("Coffee, 95 mg caffeine") { add(.drink(.caffeine, amount: 95), "A coffee") }
            case .sleep: ForEach([6.0, 6.5, 7, 7.5, 8, 9], id: \.self) { hours in Button(Words.hours(hours)) { add(.night(hours: hours), "Slept \(Words.hours(hours))") } }
            case .journal: ForEach(JournalTag.allCases) { tag in Button(tag.rawValue.athleteTitle) { add(.tag(tag), tag.rawValue.athleteTitle) } }
            case .weight, .workout: EmptyView()
            }
            Button("Fill in a form") { done(); open(kind.form) }
        }
        .onAppear { if kind == .food { meals = stores.ask.usualMeals(6) } }
        .onChange(of: kind) { _, kind in if kind == .food { meals = stores.ask.usualMeals(6) } }
    }

    private func add(_ what: AskEntry.What, _ name: String) {
        stores.ask.add(what, named: name)
        finish()
    }

    private func finish() {
        HapticPlayer.shared.play(.confirm)
        done()
    }
}

// MARK: - Photos

enum PhotoSource { case camera, library }

struct PhotoButtons: View {
    let choose: (PhotoSource) -> Void
    var body: some View {
        if UIImagePickerController.isSourceTypeAvailable(.camera) { Button("Take a photo", systemImage: "camera") { choose(.camera) } }
        Button("Choose a photo", systemImage: "photo") { choose(.library) }
    }
}

/// Opens the camera or the library and hands over one small photo of a meal.
struct PhotoIntake: ViewModifier {
    @Binding var source: PhotoSource?
    let take: (Data?) -> Void
    @State private var showsCamera = false
    @State private var showsLibrary = false
    @State private var picked: PhotosPickerItem?
    @State private var prompt: MealPermissionStatus?

    func body(content: Content) -> some View {
        content
            .onChange(of: source) { _, source in
                switch source {
                case .camera:
                    let status = MealPermissionManager.shared.status(for: .camera)
                    if status == .authorized { showsCamera = true } else { prompt = status }
                case .library: showsLibrary = true
                case nil: break
                }
                self.source = nil
            }
            .photosPicker(isPresented: $showsLibrary, selection: $picked, matching: .images)
            .onChange(of: picked) { _, item in
                guard let item else { return }
                picked = nil
                Task { take(await Self.small(try? await item.loadTransferable(type: Data.self))) }
            }
            .fullScreenCover(isPresented: $showsCamera) {
                CameraPicker { image in Task { take(await Self.small(image.jpegData(compressionQuality: 0.9))) } }.ignoresSafeArea()
            }
            .sheet(isPresented: Binding { prompt != nil } set: { if !$0 { prompt = nil } }) {
                MealPermissionPrimingView(kind: .camera, status: prompt ?? .denied, onContinue: allow, onNotNow: { prompt = nil })
            }
    }

    private func allow() {
        guard prompt == .notDetermined else {
            MealPermissionManager.shared.openSettings()
            prompt = nil
            return
        }
        Task {
            let isAllowed = await MealPermissionManager.shared.request(.camera)
            prompt = nil
            guard isAllowed else { return }
            // The sheet has to be gone before the camera can cover the screen.
            try? await Task.sleep(for: .milliseconds(450))
            showsCamera = true
        }
    }

    private static func small(_ data: Data?) async -> Data? {
        guard let data else { return nil }
        return await Task.detached(priority: .userInitiated) { NutritionService.smallPhoto(data) }.value
    }
}
