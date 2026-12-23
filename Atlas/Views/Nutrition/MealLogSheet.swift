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
    @State private var aiNote: String = ""
    @State private var aiItems: [NutritionEstimateItem] = []

    // Photo state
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

    private let mealTypes: [(id: String, label: String)] = [
        ("breakfast",    "Breakfast"),
        ("lunch",        "Lunch"),
        ("dinner",       "Dinner"),
        ("snack",        "Snack"),
        ("pre_workout",  "Pre-WO"),
        ("post_workout", "Post-WO"),
    ]

    private var canSave: Bool {
        let hasDescription = !description.trimmingCharacters(in: .whitespaces).isEmpty
        let hasCalories = Int(caloriesText) != nil
        let hasItems = !aiItems.isEmpty
        return hasDescription || hasCalories || hasItems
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

    // Same gradient flare as the Nutrition dashboard so the sheet feels cohesive.
    private var nutritionBackdrop: some View {
        ZStack {
            Color.black
            LinearGradient(
                colors: [Color(hex: "2E7DFF"), Color(hex: "1E5FE0").opacity(0.5),
                         Color(hex: "0B1E45").opacity(0.35), Color.black],
                startPoint: .top, endPoint: .bottom
            )
            RadialGradient(
                colors: [Color(hex: "8FC0FF").opacity(0.35), .clear],
                center: .init(x: 0.5, y: 0.0), startRadius: 4, endRadius: 300
            )
        }
        .ignoresSafeArea()
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    // ── Meal Type Picker ──────────────────────────────
                    mealTypePicker

                    // ── Photo capture / attached photo ────────────────
                    if let image = pickedImage {
                        photoCard(image)
                    } else {
                        photoPromptCard
                    }

                    // ── Food Description ──────────────────────────────
                    descriptionCard

                    // ── Nutrition Fields (always editable) ───────────
                    if service.isEstimating {
                        AnalyzingCard(isPhoto: pickedImage != nil)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    } else {
                        nutritionCard
                    }

                    // ── Error ─────────────────────────────────────────
                    if let err = errorMessage {
                        Text(err)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.readinessRed)
                            .padding(.horizontal, Theme.Spacing.md)
                    }

                    Spacer().frame(height: Theme.Spacing.xxl + 40)
                }
                .padding(.horizontal, Theme.Spacing.md)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: service.isEstimating)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: pickedImage != nil)
            }
            .background(nutritionBackdrop)
            .navigationTitle("Log Meal")
            .navigationBarTitleDisplayMode(.inline)
            .presentationBackground(.black)
            .confirmationDialog("Add a meal photo", isPresented: $showPhotoSource, titleVisibility: .visible) {
                if cameraAvailable {
                    Button("Take Photo") { gatePermission(.camera) }
                }
                Button("Choose from Library") { showLibraryPicker = true }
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
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        guard canSave, !isSaving, !service.isEstimating else { return }
                        Task { await save() }
                    } label: {
                        HStack(spacing: 6) {
                            if isSaving || service.isEstimating {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Text("Save")
                                    .font(Theme.Font.headline)
                            }
                        }
                        .foregroundStyle(canSave ? Color.white : Color.white.opacity(0.45))
                        .frame(minWidth: 48)
                    }
                    .allowsHitTesting(canSave && !isSaving && !service.isEstimating)
                    .accessibilityHint(canSave ? "Logs this meal" : "Enter meal details before saving")
                }
            }
        }
    }

    // MARK: - Meal Type Picker

    private var mealTypePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.xs) {
                ForEach(mealTypes, id: \.id) { meal in
                    Button {
                        withAnimation(.bouncy) { selectedMealType = meal.id }
                    } label: {
                        Text(meal.label)
                            .font(Theme.Font.rounded(13, weight: .semibold))
                            .foregroundStyle(selectedMealType == meal.id ? Theme.accentSecondary : Theme.textSecondary)
                            .padding(.horizontal, Theme.Spacing.sm)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(meal.label)
                    .accessibilityValue(selectedMealType == meal.id ? "Selected" : "")
                    .accessibilityAddTraits(selectedMealType == meal.id ? .isSelected : [])
                    .background(
                        Capsule()
                            .fill(selectedMealType == meal.id ? Theme.accent.opacity(0.22) : Color.white.opacity(0.06))
                    )
                    .overlay(
                        Capsule()
                            .stroke(selectedMealType == meal.id ? Theme.accent.opacity(0.5) : Color.clear, lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - Photo Prompt Card (no photo yet)

    private var photoPromptCard: some View {
        Button {
            dismissKeyboard()
            showPhotoSource = true
        } label: {
            GlassEffectContainer {
                HStack(spacing: Theme.Spacing.md) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(Theme.accentSecondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Snap your meal")
                            .font(Theme.Font.rounded(16, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Take or upload a photo — Atlas reads the plate and estimates each item.")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary.opacity(0.7))
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
        .buttonStyle(.plain)
        .disabled(service.isEstimating)
        .accessibilityLabel("Add meal photo")
        .accessibilityHint("Choose the camera or photo library for nutrition estimation")
    }

    // MARK: - Photo Card (photo attached)

    private func photoCard(_ image: UIImage) -> some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(alignment: .top, spacing: Theme.Spacing.sm) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                        )
                        .accessibilityLabel("Selected meal photo")
                        .accessibilityIgnoresInvertColors()

                    VStack(alignment: .leading, spacing: 6) {
                        Text("ADD DETAILS (OPTIONAL)")
                            .font(Theme.Font.rounded(11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                        TextField("e.g. homemade dal, about 2 rotis, ~1 cup rice", text: $photoDetails, axis: .vertical)
                            .font(Theme.Font.callout)
                            .foregroundStyle(.white)
                            .lineLimit(2...4)
                            .tint(Theme.accent)
                        Text("Anything you know before it's sent makes the estimate sharper.")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                HStack(spacing: Theme.Spacing.xs) {
                    Button {
                        dismissKeyboard()
                        showPhotoSource = true
                    } label: {
                        Label("Retake", systemImage: "arrow.triangle.2.circlepath.camera")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.accentSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.glass)
                    .tint(Theme.accent)
                    .disabled(service.isEstimating)

                    Button {
                        dismissKeyboard()
                        Task { await runPhotoEstimate() }
                    } label: {
                        Label(aiItems.isEmpty ? "Analyze Photo" : "Re-analyze", systemImage: "sparkles")
                            .font(Theme.Font.rounded(15, weight: .semibold))
                            .foregroundStyle(Theme.accentSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.glassProminent)
                    .tint(Theme.accent)
                    .disabled(service.isEstimating)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Description Card

    private var descriptionCard: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("OR DESCRIBE WHAT YOU ATE")
                    .font(Theme.Font.rounded(12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))

                TextField("e.g. chicken breast 250g with rice and broccoli", text: $description, axis: .vertical)
                    .font(Theme.Font.rounded(17, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(3...6)
                    .tint(Theme.accent)

                if speech.isRecording {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Theme.readinessRed)
                            .frame(width: 7, height: 7)
                        Text("Listening...")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                    }
                } else if let speechError = speech.errorMessage {
                    Text(speechError)
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.readinessRed)
                }

                HStack(spacing: Theme.Spacing.xs) {
                    Button {
                        dismissKeyboard()
                        if speech.isRecording {
                            speech.cancelRecording()
                        } else {
                            gatePermission(.voiceDictation)
                        }
                    } label: {
                        Label(speech.isRecording ? "Stop" : "Talk", systemImage: speech.isRecording ? "stop.fill" : "mic.fill")
                            .font(Theme.Font.callout)
                            .foregroundStyle(speech.isRecording ? Theme.readinessRed : Theme.accentSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.glass)
                    .tint(speech.isRecording ? Theme.readinessRed : Theme.accent)
                    .disabled(service.isEstimating)

                    Button {
                        dismissKeyboard()
                        Task { await runEstimate() }
                    } label: {
                        Label("Estimate with AI", systemImage: "sparkles")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.accentSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.xs)
                    }
                    .buttonStyle(.glass)
                    .tint(Theme.accent)
                    .disabled(description.trimmingCharacters(in: .whitespaces).isEmpty || service.isEstimating || speech.isRecording)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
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

    // MARK: - Nutrition Card (always editable, AI pre-fills)

    private var nutritionCard: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text("NUTRITION (OPTIONAL)")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if !aiNote.isEmpty {
                        Label("AI filled", systemImage: "sparkles")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.accent.opacity(0.7))
                    }
                }

                // Per-item breakdown with editable amounts when AI returned items
                if !aiItems.isEmpty {
                    editableItemsList
                    Divider().background(Theme.textSecondary.opacity(0.12))
                }

                HStack(spacing: Theme.Spacing.sm) {
                    macroField("Calories", text: $caloriesText, unit: "kcal", color: Theme.metricCalories)
                    macroField("Protein", text: $proteinText, unit: "g", color: Theme.accentRunning)
                }
                HStack(spacing: Theme.Spacing.sm) {
                    macroField("Carbs", text: $carbsText, unit: "g", color: Theme.accent)
                    macroField("Fat", text: $fatText, unit: "g", color: Theme.textSecondary)
                }

                if !aiNote.isEmpty {
                    Text(aiNote)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .padding(.top, 2)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Editable Items List

    private var editableItemsList: some View {
        VStack(spacing: Theme.Spacing.xs) {
            HStack {
                Text("DETECTED ITEMS")
                    .font(Theme.Font.rounded(11, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer()
                Text("adjust grams — totals update live")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }

            ForEach(aiItems.indices, id: \.self) { idx in
                MealItemEditRow(item: aiItems[idx]) { newGrams in
                    updateGrams(itemIndex: idx, to: newGrams)
                }
            }
        }
    }

    // MARK: - Estimating Card / Analyzing animation

    private func macroField(_ label: String, text: Binding<String>, unit: String, color: Color = Theme.textSecondary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(label) (\(unit))")
                .font(Theme.Font.rounded(12, weight: .bold))
                .foregroundStyle(.white.opacity(0.75))
            TextField("0", text: text)
                .keyboardType(.decimalPad)
                .font(Theme.Font.rounded(18, weight: .bold))
                .foregroundStyle(.white)
                .tint(Theme.accent)
                .padding(.horizontal, Theme.Spacing.sm)
                .padding(.vertical, Theme.Spacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: Theme.Radius.sm)
                        .fill(color.opacity(0.08))
                )
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Photo Estimate Action

    private func attachPhoto(_ image: UIImage) {
        errorMessage = nil
        withAnimation(.easeOut(duration: 0.25)) {
            pickedImage = image
            aiItems = []
        }
    }

    private func runPhotoEstimate() async {
        guard let image = pickedImage,
              let data = image.jpegData(compressionQuality: 0.9) else {
            errorMessage = "Couldn't read that photo. Try taking it again."
            return
        }
        errorMessage = nil
        let est = await service.estimateNutrition(imageData: data, details: photoDetails)
        applyEstimate(est)
    }

    // MARK: - AI Estimate Action (text)

    private func runEstimate() async {
        guard !description.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        errorMessage = nil
        let est = await service.estimateNutrition(description: description)
        applyEstimate(est)
    }

    private func applyEstimate(_ est: NutritionEstimate?) {
        if let est {
            withAnimation(.easeOut(duration: 0.25)) {
                aiItems = est.items
                aiNote = est.brief_note
            }
            if aiItems.isEmpty {
                caloriesText = "\(est.calories)"
                proteinText  = String(format: "%.0f", est.protein_g)
                carbsText    = String(format: "%.0f", est.carbs_g)
                fatText      = String(format: "%.0f", est.fat_g)
                fiberText    = String(format: "%.0f", est.fiber_g)
            } else {
                syncTotalsFromItems()
            }
        } else {
            errorMessage = service.lastEstimateError ?? "Could not estimate. Check your connection and try again."
        }
    }

    // MARK: - On-device grams recompute

    private func updateGrams(itemIndex: Int, to newGrams: Double) {
        guard aiItems.indices.contains(itemIndex) else { return }
        aiItems[itemIndex] = aiItems[itemIndex].scaled(toGrams: newGrams)
        syncTotalsFromItems()
    }

    /// Keeps the displayed Calories / Protein / Carbs / Fat totals in sync with
    /// the (possibly edited) per-item values.
    private func syncTotalsFromItems() {
        let cal = aiItems.reduce(0) { $0 + $1.calories }
        let pro = aiItems.reduce(0.0) { $0 + $1.protein_g }
        let carb = aiItems.reduce(0.0) { $0 + $1.carbs_g }
        let fat = aiItems.reduce(0.0) { $0 + $1.fat_g }
        let fiber = aiItems.reduce(0.0) { $0 + $1.fiber_g }
        caloriesText = "\(cal)"
        proteinText  = String(format: "%.0f", pro)
        carbsText    = String(format: "%.0f", carb)
        fatText      = String(format: "%.0f", fat)
        fiberText    = String(format: "%.0f", fiber)
    }

    // MARK: - Save

    private func save() async {
        let desc = description.trimmingCharacters(in: .whitespaces)
        guard canSave else { return }

        isSaving = true
        defer { isSaving = false }

        // Auto-estimate if user has a description but no manually-entered values
        let hasManualValues = Int(caloriesText) != nil || Double(proteinText) != nil
        if !desc.isEmpty && !hasManualValues && aiItems.isEmpty {
            let est = await service.estimateNutrition(description: desc)
            if let est {
                aiItems      = est.items
                aiNote       = est.brief_note
                if aiItems.isEmpty {
                    caloriesText = "\(est.calories)"
                    proteinText  = String(format: "%.0f", est.protein_g)
                    carbsText    = String(format: "%.0f", est.carbs_g)
                    fatText      = String(format: "%.0f", est.fat_g)
                } else {
                    syncTotalsFromItems()
                }
            }
        }

        let loggedAt = loggedAtForSave()

        do {
            // If we have per-item data, log each ingredient separately
            if !aiItems.isEmpty {
                for item in aiItems {
                    try await service.logMeal(
                        userId: userId,
                        mealType: selectedMealType,
                        description: item.name,
                        calories: item.calories,
                        proteinG: item.protein_g,
                        carbsG: item.carbs_g,
                        fatG: item.fat_g,
                        fiberG: item.fiber_g,
                        sugarG: item.sugar_g,
                        sodiumMg: item.sodium_mg,
                        saturatedFatG: item.saturated_fat_g,
                        aiAnalysis: nil,
                        loggedAt: loggedAt
                    )
                }
            } else {
                let calories = Int(caloriesText)
                let protein  = Double(proteinText)
                let carbs    = Double(carbsText)
                let fat      = Double(fatText)
                let fiber    = Double(fiberText)
                try await service.logMeal(
                    userId: userId,
                    mealType: selectedMealType,
                    description: desc.isEmpty ? (selectedMealType.capitalized) : desc,
                    calories: calories,
                    proteinG: protein,
                    carbsG: carbs,
                    fatG: fat,
                    fiberG: fiber,
                    aiAnalysis: aiNote.isEmpty ? nil : aiNote,
                    loggedAt: loggedAt
                )
            }
            NotificationService.shared.cancelEveningReminderForToday()
            await AtlasIntentDonations.donateMeal(description: desc.isEmpty ? aiItems.first?.name ?? "" : desc)
            onSaved()
            dismiss()
        } catch {
            errorMessage = "Failed to save. \(error.localizedDescription)"
        }
    }

    private func loggedAtForSave() -> Date? {
        guard let targetDate else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let dateParts = calendar.dateComponents([.year, .month, .day], from: targetDate)
        let timeParts = calendar.dateComponents([.hour, .minute, .second], from: now)

        var components = DateComponents()
        components.year = dateParts.year
        components.month = dateParts.month
        components.day = dateParts.day
        components.hour = timeParts.hour
        components.minute = timeParts.minute
        components.second = timeParts.second

        return calendar.date(from: components) ?? targetDate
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

// MARK: - MealItemEditRow
// One detected food with a live-editable gram amount. Editing grams calls back
// so the parent can rescale the item on-device; the calories/macros shown here
// come from the (already rescaled) item passed in.

private struct MealItemEditRow: View {
    let item: NutritionEstimateItem
    let onGrams: (Double) -> Void

    @State private var gramsText: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name)
                    .font(Theme.Font.rounded(14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text("\(item.calories) kcal")
                    .font(Theme.Font.rounded(14, weight: .bold))
                    .foregroundStyle(Theme.metricCalories)
                    .monospacedDigit()
            }

            HStack(spacing: Theme.Spacing.sm) {
                if item.isRescalable {
                    gramsEditor
                } else {
                    Text(item.quantity.isEmpty ? "—" : item.quantity)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer(minLength: 4)
                macroChip("P", value: item.protein_g, color: Theme.accentRunning)
                macroChip("C", value: item.carbs_g, color: Theme.accent)
                macroChip("F", value: item.fat_g, color: Theme.textSecondary)
            }
        }
        .padding(Theme.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .onAppear { seedGrams() }
        .onChange(of: item.grams) { _, _ in seedGrams() }
    }

    private var gramsEditor: some View {
        HStack(spacing: 6) {
            stepButton(
                systemName: "minus",
                accessibilityLabel: "Decrease \(item.name) by 10 grams"
            ) { adjust(by: -10) }

            HStack(spacing: 2) {
                TextField("0", text: $gramsText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .frame(width: 44)
                    .font(Theme.Font.rounded(15, weight: .bold))
                    .foregroundStyle(.white)
                    .tint(Theme.accent)
                    .monospacedDigit()
                    .accessibilityLabel("\(item.name) amount in grams")
                    .accessibilityValue("\(gramsText.isEmpty ? "0" : gramsText) grams")
                    .onChange(of: gramsText) { _, newValue in
                        commit(newValue)
                    }
                Text("g")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.sm)
                    .fill(Color.white.opacity(0.08))
            )

            stepButton(
                systemName: "plus",
                accessibilityLabel: "Increase \(item.name) by 10 grams"
            ) { adjust(by: 10) }
        }
    }

    private func stepButton(
        systemName: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.accentSecondary)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.accent.opacity(0.2)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private func macroChip(_ label: String, value: Double, color: Color) -> some View {
        HStack(spacing: 2) {
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(color)
            Text(String(format: "%.0fg", value))
                .font(Theme.Font.rounded(12, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .monospacedDigit()
        }
    }

    private func seedGrams() {
        gramsText = item.grams > 0 ? "\(Int(item.grams.rounded()))" : ""
    }

    private func adjust(by delta: Double) {
        let current = Double(gramsText) ?? item.grams
        let next = max(0, (current + delta).rounded())
        gramsText = "\(Int(next))"       // triggers onChange → commit
    }

    private func commit(_ text: String) {
        // Clamp to a sane range so a stray keypress can't produce absurd macros.
        guard let value = Double(text), value >= 0, value <= 5000 else { return }
        onGrams(value)
    }
}

// MARK: - AnalyzingCard
// A lively loading state so a slow vision/estimate round-trip never reads as a
// frozen app: shimmering bar, pulsing sparkles, and cycling status text.

private struct AnalyzingCard: View {
    let isPhoto: Bool

    @State private var phase: CGFloat = -1
    @State private var pulse = false
    @State private var messageIndex = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let cadence = Timer.publish(every: 1.6, on: .main, in: .common).autoconnect()

    private var messages: [String] {
        isPhoto
        ? ["Reading your plate…", "Identifying each food…", "Estimating portions…", "Crunching the macros…"]
        : ["Reading your meal…", "Splitting the components…", "Estimating portions…", "Crunching the macros…"]
    }

    var body: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Theme.accentSecondary)
                        .scaleEffect(pulse ? 1.18 : 0.9)
                        .opacity(pulse ? 1 : 0.65)
                    Text(messages[messageIndex])
                        .font(Theme.Font.rounded(15, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(.opacity)
                        .id(messageIndex)
                    Spacer(minLength: 0)
                }

                // Indeterminate shimmer bar
                GeometryReader { geo in
                    let width = geo.size.width
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(
                                    LinearGradient(
                                        colors: [.clear, Theme.accent.opacity(0.9), .clear],
                                        startPoint: .leading, endPoint: .trailing
                                    )
                                )
                                .frame(width: width * 0.4)
                                .offset(x: phase * width)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .frame(height: 6)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
        .onAppear { startAnimating() }
        .onReceive(cadence) { _ in
            withAnimation(.easeInOut(duration: 0.3)) {
                messageIndex = (messageIndex + 1) % messages.count
            }
        }
    }

    private func startAnimating() {
        guard !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            pulse = true
        }
        withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) {
            phase = 1.1
        }
    }
}

// MARK: - MealSpeechTranscriber

@MainActor
final class MealSpeechTranscriber: NSObject, ObservableObject {

    @Published var transcript: String = ""
    @Published var isRecording = false
    @Published var errorMessage: String?

    private let recognizer = SFSpeechRecognizer()
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognitionTask: SFSpeechRecognitionTask?

    func startRecordingAuthorized() {
        guard !isRecording else { return }
        Task { await startRecording() }
    }

    func cancelRecording() {
        stopRecording(cancelTask: true)
    }

    @MainActor
    private func startRecording() async {
        errorMessage = nil

        guard MealPermissionManager.shared.status(for: .voiceDictation) == .authorized else {
            errorMessage = "Enable Speech Recognition and Microphone access in Settings to dictate meals."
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

            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            self.request = request

            let inputNode = audioEngine.inputNode
            let recordingFormat = inputNode.outputFormat(forBus: 0)
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
                self?.request?.append(buffer)
            }

            audioEngine.prepare()
            try audioEngine.start()
            isRecording = true

            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                DispatchQueue.main.async {
                    guard let self else { return }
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
        if audioEngine.isRunning {
            audioEngine.stop()
            audioEngine.inputNode.removeTap(onBus: 0)
        }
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
