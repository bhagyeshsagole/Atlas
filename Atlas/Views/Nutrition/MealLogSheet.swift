import SwiftUI
import AVFoundation
import Combine
import Speech
import PhotosUI
import UIKit

struct MealPermissionPrompt: Identifiable {
    let id = UUID()
    let kind: MealPermissionKind
    let status: MealPermissionStatus
}

// MARK: - MealLogSheet

struct MealLogSheet: View {

    let userId: UUID
    let targetDate: Date?
    /// When set, the sheet opens with this photo pre-attached (used by the
    /// "Log Meal Photo" Shortcut, which hands off the captured image and opens
    /// the app straight into this editable pop-up).
    let initialPhoto: UIImage?
    /// Opens the camera immediately when a photo Shortcut runs without an
    /// image supplied by a preceding Shortcuts action.
    let startWithCamera: Bool
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var type
    @State private var service = NutritionService.shared
    @StateObject private var speech = MealSpeechTranscriber()

    // Form state
    @State private var selectedMealType: String = "breakfast"
    @State private var description: String = ""
    @State private var caloriesText: String = ""
    @State private var proteinText: String = ""
    @State private var carbsText: String = ""
    @State private var fatText: String = ""
    @State private var fiberText: String = ""
    @State private var draft = MealDraft()
    @State private var confirmUnusual = false
    @State private var estimateFailed = false
    @State private var libraryOpen = false
    @State private var pendingRemoval: MealDraft.Food?
    private var stores: AthleteStores? {
        guard let stores = AthleteSession.shared.stores, stores.account == userId, stores.sharing.scope.canEdit else { return nil }
        return stores
    }
    @State private var lastEstimateWasPhoto = false
    @State private var omitEstimate = false
    @State private var invalidPortions: Set<UUID> = []
    private var aiNote: String { draft.note }
    private var aiItems: [NutritionEstimateItem] { draft.foods.map(\.item) }

    @State private var pickedImage: UIImage? = nil
    @State private var photoDetails: String = ""
    @State private var showPhotoSource = false
    @State private var showCamera = false
    @State private var showLibraryPicker = false
    @State private var libraryItem: PhotosPickerItem? = nil
    @State private var didAttachInitialPhoto = false
    @State private var didStartInitialCamera = false
    @State private var permissionPrompt: MealPermissionPrompt?

    // Save state
    @State private var isSaving = false
    @State private var errorMessage: String? = nil

    private var canSave: Bool {
        let hasDescription = !description.trimmingCharacters(in: .whitespaces).isEmpty
        let hasCalories = Int(caloriesText) != nil
        let hasItems = !aiItems.isEmpty
        return (hasDescription || hasCalories || hasItems) && invalidPortions.isEmpty
    }

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    init(
        userId: UUID,
        targetDate: Date? = nil,
        initialPhoto: UIImage? = nil,
        startWithCamera: Bool = false,
        onSaved: @escaping () -> Void
    ) {
        self.userId = userId
        self.targetDate = targetDate
        self.initialPhoto = initialPhoto
        self.startWithCamera = startWithCamera
        self.onSaved = onSaved
    }

    var body: some View {
        NavigationStack {
            AtlasPage(spacing: AtlasDesign.Space.group) {
                mealChoice
                whatYouAte
                if service.isEstimating {
                    AnalyzingCard(isPhoto: pickedImage != nil).transition(.opacity)
                } else {
                    nutrition
                }
                if let err = errorMessage { Text(err).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
                if let fuel = stores?.fuel, !fuel.templates.isEmpty || !fuel.meals.isEmpty {
                    Button { libraryOpen = true } label: { AtlasRow("Saved meals", detail: "Repeat a meal or copy a day", opens: true) }
                        .buttonStyle(PressStyle()).disabled(canSave || pickedImage != nil || service.isEstimating)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: service.isEstimating)
            .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: pickedImage != nil)
            .disabled(isSaving)
            .interactiveDismissDisabled(isSaving)
            .alert("Check these amounts", isPresented: $confirmUnusual) {
                Button("Save meal") { Task { await save(confirmed: true) } }
                Button("Review amounts", role: .cancel) {}
            } message: {
                Text("One or more amounts are high for a single meal. Check for an extra digit.")
            }
            .sheet(isPresented: $libraryOpen) {
                if let stores {
                    NavigationStack {
                        MealLibrary(stores: stores, target: MealDraft(day: targetDate).date()) {
                            libraryOpen = false
                            onSaved()
                            dismiss()
                        }.toolbar {
                            ToolbarItem(placement: .cancellationAction) { Button("Close") { libraryOpen = false } }
                        }
                    }
                }
            }
            .alert("Remove this food?", isPresented: Binding(get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }), presenting: pendingRemoval) { food in
                Button("Remove \(food.item.name)", role: .destructive) {
                    invalidPortions.remove(food.id)
                    draft.remove(food.id)
                    if draft.foods.isEmpty { draft.removeEstimate() }
                    syncTotals()
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Couldn’t estimate this meal", isPresented: $estimateFailed) {
                Button("Try again") {
                    Task {
                        if lastEstimateWasPhoto { await runPhotoEstimate() }
                        else { await runEstimate() }
                    }
                }
                Button("Enter nutrition myself") { errorMessage = nil }
                if canSave {
                    Button("Save without an estimate") {
                        omitEstimate = true
                        Task { await save() }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text((service.lastEstimateError ?? "Couldn’t get an estimate.") + " Your meal is still here. Enter the amounts or save the description.")
            }
            .navigationTitle("Log a meal")
            .navigationBarTitleDisplayMode(.inline)
            .presentationBackground { AtlasRoom() }
            .confirmationDialog("Add a meal photo", isPresented: $showPhotoSource, titleVisibility: .visible) {
                if cameraAvailable {
                    Button("Take a photo") { gatePermission(.camera) }
                }
                Button("Choose from your photos") { showLibraryPicker = true }
                Button("Cancel", role: .cancel) {}
            }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    attachPhoto(image)
                }
                .ignoresSafeArea()
            }
            .sheet(item: $permissionPrompt) { prompt in
                MealPermissionPrimingView(
                    kind: prompt.kind,
                    status: prompt.status,
                    onContinue: { handlePermissionContinue(prompt) },
                    onNotNow: { permissionPrompt = nil }
                )
            }
            .photosPicker(isPresented: $showLibraryPicker, selection: $libraryItem, matching: .images)
            .onChange(of: libraryItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self),
                       let image = UIImage(data: data) {
                        await MainActor.run { attachPhoto(image) }
                    }
                    await MainActor.run { libraryItem = nil }
                }
            }
            .onChange(of: speech.transcript) { _, transcript in
                description = transcript
            }
            .onAppear {
                if let prefilled = AppDeepLinkRouter.shared.pendingMealDescription {
                    description = prefilled
                    AppDeepLinkRouter.shared.pendingMealDescription = nil
                }
                if !didAttachInitialPhoto, let initialPhoto {
                    didAttachInitialPhoto = true
                    pickedImage = initialPhoto
                } else if startWithCamera, cameraAvailable, !didStartInitialCamera {
                    didStartInitialCamera = true
                    Task { @MainActor in
                        await Task.yield()
                        gatePermission(.camera)
                    }
                }
            }
            .onDisappear {
                speech.cancelRecording()
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving" : "Save") {
                        guard canSave, !isSaving, !service.isEstimating else { return }
                        Task { await save() }
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave || isSaving || service.isEstimating)
                    .accessibilityHint(canSave ? "Logs this meal" : "Enter meal details before saving")
                }
            }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    // MARK: - Which meal

    private var mealChoice: some View { MealChoice(selection: $selectedMealType) }

    // MARK: - What you ate

    private var whatYouAte: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                TextField("What did you eat? Foods and portions", text: $description, axis: .vertical).font(.title3).lineLimit(2...6)
                if speech.isRecording {
                    Label("Listening", systemImage: "waveform").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                } else if let speechError = speech.errorMessage {
                    Text(speechError).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning)
                }
                if let image = pickedImage { photo(image) }
                // At the largest text sizes the button gets a row of its own.
                let row = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: AtlasDesign.Space.related)) : AnyLayout(HStackLayout(spacing: AtlasDesign.Space.tight))
                row {
                    HStack(spacing: AtlasDesign.Space.tight) {
                        Button {
                            dismissKeyboard()
                            if speech.isRecording { speech.cancelRecording() } else { gatePermission(.voiceDictation) }
                        } label: { Label(speech.isRecording ? "Stop" : "Talk", systemImage: speech.isRecording ? "stop.fill" : "mic").labelStyle(.iconOnly) }
                        .buttonStyle(ChipStyle(isOn: speech.isRecording))
                        Button {
                            dismissKeyboard()
                            showPhotoSource = true
                        } label: { Label(pickedImage == nil ? "Add a meal photo" : "Use another photo", systemImage: "camera").labelStyle(.iconOnly) }
                        .buttonStyle(ChipStyle())
                        .accessibilityHint("Choose the camera or photo library for nutrition estimation")
                    }
                    if !type.isAccessibilitySize { Spacer(minLength: 0) }
                    Button(aiItems.isEmpty ? "Estimate with AI" : "Estimate again") {
                        dismissKeyboard()
                        Task { if pickedImage != nil { await runPhotoEstimate() } else { await runEstimate() } }
                    }
                    .buttonStyle(ChipStyle(isOn: true))
                    .disabled(pickedImage == nil && description.trimmingCharacters(in: .whitespaces).isEmpty || speech.isRecording)
                }
                .disabled(service.isEstimating)
            }
        }
    }

    private func photo(_ image: UIImage) -> some View {
        HStack(alignment: .top, spacing: AtlasDesign.Space.related) {
            Image(uiImage: image).resizable().scaledToFill().frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel("Selected meal photo").accessibilityIgnoresInvertColors()
            TextField("Anything the photo doesn’t show, such as oil or portions", text: $photoDetails, axis: .vertical).lineLimit(2...4)
        }
    }

    private func gatePermission(_ kind: MealPermissionKind) {
        let status = MealPermissionManager.shared.status(for: kind)
        if status == .authorized {
            continueAfterPermission(kind)
        } else {
            permissionPrompt = MealPermissionPrompt(kind: kind, status: status)
        }
    }

    private func handlePermissionContinue(_ prompt: MealPermissionPrompt) {
        if prompt.status == .denied || prompt.status == .restricted {
            MealPermissionManager.shared.openSettings()
            permissionPrompt = nil
            return
        }

        Task {
            let granted = await MealPermissionManager.shared.request(prompt.kind)
            permissionPrompt = nil
            if granted {
                continueAfterPermission(prompt.kind)
            } else {
                permissionPrompt = MealPermissionPrompt(
                    kind: prompt.kind,
                    status: MealPermissionManager.shared.status(for: prompt.kind)
                )
            }
        }
    }

    private func continueAfterPermission(_ kind: MealPermissionKind) {
        switch kind {
        case .camera:
            showCamera = true
        case .voiceDictation:
            speech.startRecordingAuthorized()
        }
    }

    // MARK: - Nutrition

    private var nutrition: some View {
        AtlasSection("Nutrition") {
            if !aiItems.isEmpty {
                if let review = draft.review { FoodReviewHeader(review: review, foods: draft.foods) }
                VStack(spacing: 0) { ForEach(draft.foods) { food in foodRow(food) } }
                if !invalidPortions.isEmpty { Text("Enter a portion from 0 to 5,000 grams.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
            }
            VStack(spacing: 0) {
                amount("Energy", text: $caloriesText, unit: "kcal")
                amount("Protein", text: $proteinText, unit: "g")
                amount("Carbs", text: $carbsText, unit: "g")
                amount("Fat", text: $fatText, unit: "g")
                amount("Fiber", text: $fiberText, unit: "g")
            }
            if !aiNote.isEmpty { Text("Estimated. \(aiNote)").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        } more: {
            if !aiItems.isEmpty {
                Button("Enter totals instead") {
                    draft.removeEstimate()
                    invalidPortions.removeAll()
                }
            } else {
                Text("Optional").foregroundStyle(AtlasDesign.Ink.secondary)
            }
        }
    }

    @ViewBuilder private func foodRow(_ food: MealDraft.Food) -> some View {
        let check = draft.review?.checks.first { $0.id == food.id }
        MealItemEditRow(item: food.item, note: check.map { $0.needsLook ? "Check the portion" : $0.doubts.contains(.noPortion) ? "No portion size" : "\($0.confidence.rawValue.capitalized) confidence" }) { grams in
            if let grams {
                invalidPortions.remove(food.id)
                draft.setGrams(grams, of: food.id)
                syncTotals()
            } else {
                invalidPortions.insert(food.id)
            }
        } remove: { pendingRemoval = food }
        .simultaneousGesture(DragGesture(minimumDistance: 34).onEnded { drag in
            if drag.translation.width < -65 && abs(drag.translation.height) < 32 { pendingRemoval = food }
        })
        .transition(.opacity)
    }

    private func amount(_ label: String, text: Binding<String>, unit: String) -> some View { NutrientField(label: label, text: text, unit: unit).disabled(!draft.foods.isEmpty) }

    // MARK: - Photo Estimate Action

    private func attachPhoto(_ image: UIImage) {
        errorMessage = nil
        withAnimation(.easeOut(duration: 0.25)) {
            pickedImage = image
            draft.removeEstimate()
            invalidPortions.removeAll()
            syncTotals()
        }
    }

    private func runPhotoEstimate() async {
        guard let image = pickedImage,
              let data = image.jpegData(compressionQuality: 0.9) else {
            errorMessage = "Couldn't read that photo. Try taking it again."
            return
        }
        errorMessage = nil
        lastEstimateWasPhoto = true
        let est = await service.estimateNutrition(imageData: data, details: photoDetails)
        applyEstimate(est)
    }

    // MARK: - AI Estimate Action (text)

    private func runEstimate() async {
        guard !description.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        errorMessage = nil
        lastEstimateWasPhoto = false
        let est = await service.estimateNutrition(description: description)
        applyEstimate(est)
    }

    private func applyEstimate(_ est: NutritionEstimate?) {
        guard let est else {
            estimateFailed = true
            return
        }
        omitEstimate = false
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { draft.apply(est) }
        if draft.review?.first.isEmpty == false { HapticPlayer.shared.play(.warning) }
        invalidPortions.removeAll()
        syncTotals()
    }

    private func syncTotals() {
        let total = draft.total
        caloriesText = total.calories.map(String.init) ?? ""
        proteinText = total.proteinG.map { MealNumbers.text($0) } ?? ""
        carbsText = total.carbsG.map { MealNumbers.text($0) } ?? ""
        fatText = total.fatG.map { MealNumbers.text($0) } ?? ""
        fiberText = total.fiberG.map { MealNumbers.text($0) } ?? ""
    }

    private func save(confirmed: Bool = false) async {
        guard !isSaving, !service.isEstimating, canSave else { return }
        errorMessage = nil
        draft.day = targetDate
        draft.text = description.trimmed
        draft.mealType = selectedMealType
        if draft.foods.isEmpty {
            guard let numbers = MealNumbers(calories: caloriesText, protein: proteinText,
                                            carbs: carbsText, fat: fatText, fiber: fiberText) else {
                errorMessage = "Use whole calories and nonnegative amounts for each nutrient."
                return
            }
            if numbers.unusual && !confirmed { confirmUnusual = true; return }
            draft.macros = numbers.macros
        }
        guard draft.canSave else { return }
        isSaving = true
        defer { isSaving = false }
        if draft.needsEstimate && !omitEstimate && draft.macros.isEmpty {
            if pickedImage != nil { await runPhotoEstimate() } else { await runEstimate() }
            guard !estimateFailed, errorMessage == nil else { return }
        }
        do {
            try await service.log(draft, for: userId)
            HapticPlayer.shared.play(.confirm)
            if let fuel = stores?.fuel { Task { await fuel.load() } }
            await AtlasIntentDonations.donateMeal(description: draft.text.isEmpty ? aiItems.first?.name ?? selectedMealType : draft.text)
            onSaved()
            dismiss()
        } catch {
            errorMessage = "Couldn’t save the meal. Tap Save to try again."
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}

/// Breakfast, lunch and the rest as chips. Very large text gets a menu.
struct MealChoice: View {
    @Binding var selection: String
    @Environment(\.dynamicTypeSize) private var type

    static let all: [(id: String, label: String)] = [
        ("breakfast", "Breakfast"), ("lunch", "Lunch"), ("dinner", "Dinner"), ("snack", "Snack"), ("pre_workout", "Before training"), ("post_workout", "After training"),
    ]

    var body: some View {
        if type.isAccessibilitySize {
            Picker("Meal", selection: $selection) { ForEach(Self.all, id: \.id) { Text($0.label).tag($0.id) } }.pickerStyle(.menu)
        } else {
            ScrollView(.horizontal) {
                HStack(spacing: AtlasDesign.Space.tight) {
                    ForEach(Self.all, id: \.id) { meal in
                        Button(meal.label) { selection = meal.id }.buttonStyle(ChipStyle(isOn: selection == meal.id)).accessibilityValue(selection == meal.id ? "Selected" : "")
                    }
                }
            }
            .scrollIndicators(.hidden).scrollClipDisabled()
        }
    }
}

/// One amount: its name on the left, the number to type on the right.
struct NutrientField: View {
    let label: String
    @Binding var text: String
    let unit: String
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let isTall = type >= .xxLarge, layout = isTall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        VStack(spacing: 0) {
            layout {
                Text(label).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    TextField("0", text: $text).keyboardType(.decimalPad).multilineTextAlignment(isTall ? .leading : .trailing).font(.body.monospacedDigit()).frame(maxWidth: 110).accessibilityLabel("\(label), \(unit)")
                    Text(unit).foregroundStyle(AtlasDesign.Ink.secondary).frame(minWidth: 38, alignment: .leading).accessibilityHidden(true)
                }
            }
            .frame(minHeight: 48)
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5)
        }
    }
}

// MARK: - MealItemEditRow
// One detected food with a live-editable gram amount. Editing grams calls back
// so the parent can rescale the item on-device; the calories/macros shown here
// come from the (already rescaled) item passed in.

private struct MealItemEditRow: View {
    let item: NutritionEstimateItem
    var note: String?
    let onGrams: (Double?) -> Void
    var remove: () -> Void = {}

    @State private var gramsText: String = ""
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("\(item.calories) kcal").monospacedDigit()
                Button("Remove \(item.name)", systemImage: "xmark", action: remove).labelStyle(TapIcon()).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).buttonStyle(PressStyle())
            }
            let layout = size >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                if item.isRescalable { gramsEditor } else { Text(item.quantity.isEmpty ? "No quantity" : item.quantity).font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary) }
                Spacer(minLength: 4)
                Text("\(Int(item.protein_g.rounded())) g protein, \(Int(item.carbs_g.rounded())) g carbs, \(Int(item.fat_g.rounded())) g fat").font(.footnote).monospacedDigit().foregroundStyle(AtlasDesign.Ink.secondary)
            }
            if let note { Text(note).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
            Rectangle().fill(AtlasDesign.Ink.rule).frame(height: 0.5).padding(.top, 8)
        }
        .padding(.top, 8)
        .onAppear { seedGrams() }
        .onChange(of: item.grams) { _, _ in seedGrams() }
    }

    private var gramsEditor: some View {
        HStack(spacing: 0) {
            stepButton("minus", "Decrease \(item.name) by 10 grams") { adjust(by: -10) }
            TextField("0", text: $gramsText).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 44).font(.body.monospacedDigit())
                .accessibilityLabel("\(item.name) amount in grams")
                .accessibilityValue("\(gramsText.isEmpty ? "0" : gramsText) grams")
                .onChange(of: gramsText) { _, newValue in commit(newValue) }
            Text(" g").foregroundStyle(AtlasDesign.Ink.secondary)
            stepButton("plus", "Increase \(item.name) by 10 grams") { adjust(by: 10) }
        }
        .background(AtlasDesign.Paper.white(0.4), in: Capsule())
    }

    private func stepButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: symbol, action: action).labelStyle(TapIcon()).buttonStyle(PressStyle())
    }

    private func seedGrams() {
        gramsText = MealNumbers.text(item.grams)
    }

    private func adjust(by delta: Double) {
        let current = TypedNumber.value(gramsText) ?? item.grams
        let next = min(5000, max(0, current + delta))
        gramsText = MealNumbers.text(next)
    }

    private func commit(_ text: String) {
        // Clamp to a sane range so a stray keypress can't produce absurd macros.
        guard let value = TypedNumber.value(text), value >= 0, value <= 5000 else { onGrams(nil); return }
        onGrams(value)
    }
}

// MARK: - AnalyzingCard
private struct AnalyzingCard: View {
    let isPhoto: Bool

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(isPhoto ? "Estimating from the photo" : "Estimating from your words").foregroundStyle(AtlasDesign.Ink.secondary)
        }
            .padding()
            .frame(maxWidth: .infinity)
            .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - MealSpeechTranscriber

@MainActor
final class MealSpeechTranscriber: NSObject, ObservableObject {

    @Published var transcript: String = ""
    @Published var isRecording = false
    @Published var errorMessage: String?

    private lazy var recognizer = SFSpeechRecognizer()
    /// A new one for each recording. An old engine keeps the sample rate of the last microphone, and iOS ends the app when a headset changes it.
    private var audioEngine: AVAudioEngine?
    private var audioSessionActive = false
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    func startRecordingAuthorized() {
        start()
    }

    func cancelRecording() {
        stopRecording(cancelTask: true)
    }

    /// Listens on the phone when the language allows it, and through Apple otherwise.
    @MainActor
    func start() {
        guard !isRecording else { return }
        begin(localOnly: recognizer?.supportsOnDeviceRecognition == true)
    }

    @MainActor
    func startOnDevice() {
        guard !isRecording else { return }
        begin(localOnly: true)
    }

    private func begin(localOnly: Bool) {
        errorMessage = nil

        guard MealPermissionManager.shared.status(for: .voiceDictation) == .authorized else {
            errorMessage = "Allow the microphone and speech recognition for Atlas in Settings to speak instead of typing."
            return
        }
        if localOnly && recognizer?.supportsOnDeviceRecognition != true {
            errorMessage = "On-device dictation is unavailable. Type your set instead."
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            errorMessage = "Speech recognition is not available right now."
            return
        }

        recognitionTask?.cancel()
        recognitionTask = nil
        request = nil
        transcript = ""

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
            audioSessionActive = true

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = localOnly
            request.shouldReportPartialResults = true
            self.request = request

            let audioEngine = AVAudioEngine(), inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            // During a call there is no microphone to read, and iOS ends an app that listens to it anyway.
            guard recordingFormat.sampleRate > 0, recordingFormat.channelCount > 0 else {
                errorMessage = "Another app is using the microphone. Try again when it’s done, or type instead."
                stopRecording(cancelTask: true)
                return
            }
            self.audioEngine = audioEngine
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
                self?.request?.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self, self.request === request else { return }
                    if let result {
                        self.transcript = result.bestTranscription.formattedString
                    }
                    if let error {
                        self.errorMessage = error.localizedDescription
                        self.stopRecording(cancelTask: false)
                    } else if result?.isFinal == true {
                        self.stopRecording(cancelTask: false)
                    }
                }
            }
        } catch {
            errorMessage = "Could not start listening. \(error.localizedDescription)"
            stopRecording(cancelTask: true)
        }
    }

    private func stopRecording(cancelTask: Bool) {
        guard audioSessionActive else { return }
        audioSessionActive = false
        if let audioEngine {
            if audioEngine.isRunning { audioEngine.stop() }
            audioEngine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
        request?.endAudio()
        request = nil

        if cancelTask {
            recognitionTask?.cancel()
        }
        recognitionTask = nil
        isRecording = false

        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

#Preview {
    MealLogSheet(userId: UUID(), onSaved: {})
        .environment(AuthViewModel())
}
