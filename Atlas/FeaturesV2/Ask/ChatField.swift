import PhotosUI
import SwiftUI

/// What is being written: words, the kind someone picked and a photo.
struct ChatDraft: Equatable {
    var text = ""
    var kind: LogKind?
    var photo: Data?
    var isEmpty: Bool { text.trimmed.isEmpty && photo == nil }
    var message: AskMessage { AskMessage(text: text, kind: kind ?? (photo == nil ? nil : .food), photo: photo) }
}

/// The line at the bottom. The plus adds a kind or a photo, and one-tap entries for that kind stand above it.
struct ChatField: View {
    let stores: AthleteStores
    @Binding var draft: ChatDraft
    @FocusState.Binding var isTyping: Bool
    let addPhoto: (PhotoSource) -> Void
    let open: (DayForm) -> Void
    let send: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            if let kind = draft.kind { KindOptions(stores: stores, kind: kind, open: open) { draft = ChatDraft(); isTyping = false }.padding(.top, 10) }
            HStack(alignment: .bottom, spacing: 0) {
                Menu {
                    ForEach(LogKind.allCases) { kind in Button(kind.title, systemImage: kind.symbol) { pick(kind) } }
                    Divider()
                    PhotoButtons(choose: addPhoto)
                } label: { Label("Add an entry or a photo", systemImage: "plus").labelStyle(TapIcon()).font(.headline) }
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge).accessibilityIdentifier("ask.plus")
                VStack(alignment: .leading, spacing: 6) {
                    if draft.kind != nil || draft.photo != nil { attached }
                    TextField(hint, text: $draft.text, axis: .vertical)
                        .lineLimit(1...5).focused($isTyping).accessibilityIdentifier("ask.text")
                }
                .padding(.top, draft.kind == nil ? 11 : 2).padding(.bottom, 11)
                Button("Send", systemImage: "arrow.up", action: send).labelStyle(TapIcon()).font(.headline).foregroundStyle(AtlasDesign.Ink.onPrimary).dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .background { Circle().fill(AtlasDesign.Ink.primary).padding(4) }
                    .buttonStyle(PressStyle()).disabled(draft.isEmpty || stores.ask.isWorking).accessibilityIdentifier("ask.send")
            }
            .frame(minHeight: 44)
        }
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 8)
        .frame(maxWidth: AtlasDesign.Layout.readingWidth).frame(maxWidth: .infinity)
    }

    private var hint: String {
        if type.isAccessibilitySize { return "Write" }
        return draft.kind?.hint(stores.strength.unit) ?? (draft.photo == nil ? "Write what you did, or ask" : "Add what the photo doesn’t show")
    }

    private func pick(_ kind: LogKind) {
        draft.kind = kind
        isTyping = true
    }

    private var attached: some View {
        HStack(spacing: AtlasDesign.Space.tight) {
            if let photo = draft.photo, let image = UIImage(data: photo) {
                Image(uiImage: image).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous)).accessibilityLabel("Your photo")
            } else if let kind = draft.kind {
                Label(kind.title, systemImage: kind.symbol).font(.subheadline.weight(.medium))
            }
            Button("Remove", systemImage: "xmark") { draft.kind = nil; draft.photo = nil }.labelStyle(.iconOnly).font(.footnote.weight(.semibold))
                .frame(minWidth: 32, minHeight: 28).contentShape(Rectangle().inset(by: -8)).buttonStyle(PressStyle())
        }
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
        ScrollView(.horizontal) {
            HStack(spacing: AtlasDesign.Space.tight) {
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
            .buttonStyle(ChipStyle()).lineLimit(1).fixedSize()
        }
        .contentMargins(.horizontal, 12, for: .scrollContent).scrollIndicators(.hidden).clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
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
