import SwiftUI

/// The sheet behind the Atlas button. It opens at three quarters of the screen, and pulling or scrolling up makes it the whole chat.
struct AtlasSheetRoot: View {
    @Environment(AthleteSession.self) private var session
    var body: some View { if let stores = session.stores { ChatSheet(stores: stores) } }
}

struct ChatSheet: View {
    let stores: AthleteStores
    @State var height = UIDevice.current.userInterfaceIdiom == .pad ? PresentationDetent.large : .fraction(0.75)
    /// An iPad shows the chat in a window of its own, which has room for everything.
    private let isPad = UIDevice.current.userInterfaceIdiom == .pad

    var body: some View {
        AtlasChat(stores: stores, isFull: height == .large || isPad)
            .presentationDetents(isPad ? [.large] : [.fraction(0.75), .large], selection: $height)
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationBackground { AtlasRoom() }
            .onAppear { stores.ask.startFreshIfDone() }
            .task { await stores.ask.past.load() }
    }
}

/// The introduction the first time, and the chat from then on.
struct AtlasChat: View {
    let stores: AthleteStores
    let isFull: Bool

    var body: some View {
        NavigationStack {
            if stores.ask.introducedOn == nil { AskIntro(stores: stores) } else { AskPage(stores: stores, isFull: isFull) }
        }
        .tint(AtlasDesign.Ink.primary)
    }
}

struct AskPage: View {
    let stores: AthleteStores
    /// The whole screen has room for the day and for earlier conversations.
    var isFull = true
    @State private var draft = ChatDraft()
    @State private var showsChoices = false
    @State private var showsHistory = false
    @State private var form: DayForm?
    @State private var source: PhotoSource?
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var isStill

    private var ask: AskStore { stores.ask }
    /// Nothing was said yet.
    private var isEmpty: Bool { ask.turns.isEmpty && ask.state == .idle }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: AtlasDesign.Space.section) {
                    if isEmpty {
                        ChatHome(stores: stores, isFull: isFull, pick: choose, addPhoto: { source = $0 }, open: { form = $0 }, continue: resume, showHistory: { showsHistory = true }, showChoices: { showsChoices = true })
                    } else {
                        let turns = ask.turns, last = ask.isWorking ? nil : turns.last?.id
                        ForEach(turns) { AnswerView(stores: stores, answer: $0, isLast: $0.id == last && isCalm, open: { form = $0 }).padding(.top, AtlasDesign.Space.related).id($0.id) }
                        current.padding(.top, AtlasDesign.Space.related).id("now")
                    }
                }
                .padding(.horizontal, AtlasDesign.Space.gutter).padding(.top, AtlasDesign.Space.tight).padding(.bottom, AtlasDesign.Space.group)
                .frame(maxWidth: AtlasDesign.Layout.readingWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: ask.turns.last?.id) { _, id in if let id { go(to: id, .top, reader) } }
            .onChange(of: ask.isWorking) { _, isWorking in if isWorking { go(to: "now", .top, reader) } }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .atlasRoom()
        .safeAreaBar(edge: .bottom) { ChatField(stores: stores, draft: $draft, isTyping: $isTyping, addPhoto: { source = $0 }, open: { form = $0 }, pick: choose, send: send) }
        .environment(\.startSession, SessionStart(place: "chat", run: start))
        .navigationTitle("Atlas").navigationBarTitleDisplayMode(.inline)
        .toolbar { bar }
        .navigationDestination(isPresented: $showsHistory) { AskHistoryPage(stores: stores) { resume($0); showsHistory = false } }
        .sheet(isPresented: $showsChoices) { NavigationStack { AskChoices(stores: stores) }.tint(AtlasDesign.Ink.primary).presentationBackground { AtlasRoom(isCalm: true) } }
        .sheet(item: $form) { DayFormSheet(stores: stores, form: $0, follow: follow).presentationDetents([.medium, .large]).presentationBackground { AtlasRoom(isCalm: true) } }
        .modifier(PhotoIntake(source: $source) { photo in
            guard let photo else { return }
            draft.photo = photo
            if draft.command?.kind == nil { draft.command = .food }
        })
    }

    @ToolbarContentBuilder private var bar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItemGroup(placement: .primaryAction) {
            if isFull { Button("Conversations", systemImage: "clock") { showsHistory = true }.accessibilityIdentifier("ask.history") }
            Menu {
                Button("New conversation", systemImage: "square.and.pencil") { ask.startOver() }.disabled(isEmpty)
                Button("Conversations", systemImage: "clock") { showsHistory = true }
                Button("What Atlas may send", systemImage: "hand.raised") { showsChoices = true }
                Button("Meet Atlas again", systemImage: "person") { ask.introduceAgain() }
            } label: { Label("Chat options", systemImage: "ellipsis") }
                .accessibilityIdentifier("ask.options")
        }
    }

    // MARK: - What is on the page

    private var isCalm: Bool { if case .answered = ask.state { true } else { false } }

    @ViewBuilder private var current: some View {
        switch ask.state {
        case .idle, .answered: EmptyView()
        case .working(let subject):
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                said
                ChatWorking(words: ask.isPlanning ? "Planning your session" : ask.isLogging ? (ask.pending?.photo == nil ? "Reading your entry" : "Looking at your photo") : AskWords.reading(subject)) { ask.stop() }
            }
        case .care(let topic): VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) { said; CareView(topic: topic) }
        case .needsConsent: VStack(alignment: .leading, spacing: AtlasDesign.Space.group) { said; consent }
        case .failed(let failure):
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                said
                Text(AskWords.failure(failure)).font(.title3)
                ChipFlow {
                    if failure != .dailyLimit, failure != .signedOut, ask.pending != nil { Button("Try again") { ask.sayAgain() }.accessibilityIdentifier("ask.again") }
                    if let kind = ask.pending?.kind { Button("Fill in a form") { form = kind.form } }
                }
                .buttonStyle(ChipStyle())
            }
        }
    }

    @ViewBuilder private var said: some View { if let pending = ask.pending { SaidBubble(text: pending.text, photo: pending.photo) } }

    private var consent: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
            Text("Before I read this").font(.title2)
            Text("To answer, I send your message, a photo you add, and the training and food numbers I need to Claude, an AI service made by Anthropic. I send no name and no email address. You can take this back at any time.").font(.body)
            Button("Allow and send") {
                ask.allow(asking: true)
                ask.sayAgain()
            }
            .buttonStyle(AtlasActionStyle(emphasis: .primary)).accessibilityIdentifier("ask.allow")
            Button("Choose what may be sent") { showsChoices = true }.buttonStyle(ChipStyle())
            Text("Without it, every form works as before, and short entries such as “water 500 ml” are read on this phone.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            Button("Fill in a form") { form = ask.pending?.kind?.form ?? .write }.buttonStyle(ChipStyle())
        }
    }

    // MARK: - What it does

    private func choose(_ command: ChatCommand) {
        switch command {
        case .session: start(WorkoutLoggerService.open())
        case .run: start(WorkoutLoggerService(name: "Run", workoutType: "run"))
        case .goal: leave { AppDeepLinkRouter.shared.go(to: .feature(.goals)) }
        default:
            draft.command = command
            isTyping = command != .photo
        }
    }

    /// The session opens over the app, so the chat goes away first.
    private func start(_ logger: WorkoutLoggerService) {
        leave {
            if logger !== WorkoutSessionManager.shared.activeLogger { logger.startTimer() }
            WorkoutSessionManager.shared.startSession(logger)
        }
    }

    private func leave(_ then: @escaping @MainActor () -> Void) {
        isTyping = false
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            then()
        }
    }

    private func send() {
        guard !draft.isEmpty, !ask.isWorking else { return }
        ask.say(draft.message)
        draft = ChatDraft()
        isTyping = false
    }

    private func resume(_ thread: AskThread) { ask.open(thread) }

    private func go(to id: some Hashable, _ anchor: UnitPoint, _ reader: ScrollViewProxy) {
        Task { @MainActor in
            // The new turn needs one layout before it can be found.
            try? await Task.sleep(for: .milliseconds(60))
            withAnimation(isStill ? nil : .smooth(duration: 0.3)) { reader.scrollTo(id, anchor: anchor) }
        }
    }

    /// The form with every kind can hand over to another place. It closes the chat, because that place is behind it.
    private func follow(_ place: QuickDestination) {
        form = nil
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            switch place {
            case .workout: form = .finished(.now)
            case .meal(let text):
                AppDeepLinkRouter.shared.pendingMealDescription = text
                form = .meal(.now)
            case .camera:
                AppDeepLinkRouter.shared.pendingMealCameraCapture = true
                form = .meal(.now)
            case .url(let url):
                dismiss()
                _ = AppDeepLinkRouter.shared.route(url)
            }
        }
    }
}

/// A small pentagon that sends a wave while something is being read.
private struct ChatWorking: View {
    let words: String
    let stop: () -> Void
    @State private var wave = 0
    @ScaledMetric private var side = 54.0

    var body: some View {
        HStack(spacing: AtlasDesign.Space.related) {
            DotView(picture: .pentagon(size: 5, core: 1, parts: DayShape.Kind.allCases.map { .init(DotRole($0), 0.55) }, body: [.init(.hrv, 0.6)], palette: Look.shared.palette), wave: wave).frame(width: side, height: side).accessibilityHidden(true)
            Text(words).font(.title3).contentTransition(.opacity).accessibilityAddTraits(.updatesFrequently)
            Spacer(minLength: 0)
            Button("Stop", action: stop).buttonStyle(ChipStyle()).accessibilityIdentifier("ask.stop")
        }
        .task {
            while !Task.isCancelled {
                wave += 1
                try? await Task.sleep(for: .milliseconds(1_300))
            }
        }
    }
}
