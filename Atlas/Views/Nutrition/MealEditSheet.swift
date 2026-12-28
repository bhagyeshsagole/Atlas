import SwiftUI

// MARK: - MealEditSheet

struct MealEditSheet: View {

    let log: FoodLog
    let userId: UUID
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var service = NutritionService.shared
    @StateObject private var speech = MealSpeechTranscriber()

    @State private var selectedMealType: String
    @State private var description: String
    @State private var caloriesText: String
    @State private var proteinText: String
    @State private var carbsText: String
    @State private var fatText: String
    @State private var fiberText: String
    @State private var sugarText: String
    @State private var sodiumText: String
    @State private var saturatedFatText: String
    @State private var aiNote: String
    @State private var aiItems: [NutritionEstimateItem] = []
    @State private var loggedAt: Date

    @State private var isSaving = false
    @State private var confirmUnusual = false
    @State private var showDeleteConfirm = false
    @State private var errorMessage: String? = nil
    @State private var permissionPrompt: MealPermissionPrompt?

    init(log: FoodLog, userId: UUID, onSaved: @escaping () -> Void) {
        self.log    = log
        self.userId = userId
        self.onSaved = onSaved
        _selectedMealType = State(initialValue: log.meal_type)
        _description      = State(initialValue: log.description)
        _caloriesText     = State(initialValue: log.calories.map(String.init) ?? "")
        _proteinText      = State(initialValue: log.protein_g.map { MealNumbers.text($0) } ?? "")
        _carbsText        = State(initialValue: log.carbs_g.map { MealNumbers.text($0) } ?? "")
        _fatText          = State(initialValue: log.fat_g.map { MealNumbers.text($0) } ?? "")
        _fiberText        = State(initialValue: log.fiber_g.map { MealNumbers.text($0) } ?? "")
        _sugarText        = State(initialValue: log.sugar_g.map { MealNumbers.text($0) } ?? "")
        _sodiumText       = State(initialValue: log.sodium_mg.map { MealNumbers.text($0) } ?? "")
        _saturatedFatText = State(initialValue: log.saturated_fat_g.map { MealNumbers.text($0) } ?? "")
        _aiNote           = State(initialValue: log.ai_analysis ?? "")
        _loggedAt         = State(initialValue: log.loggedAtDate ?? Date())
    }

    var body: some View {
        NavigationStack {
            AtlasPage(spacing: AtlasDesign.Space.group) {
                MealChoice(selection: $selectedMealType)
                whatYouAte
                if service.isEstimating {
                    HStack(spacing: 12) { ProgressView(); Text("Estimating from your words").foregroundStyle(AtlasDesign.Ink.secondary) }.frame(maxWidth: .infinity).padding()
                } else {
                    nutrition
                }
                DatePicker("Time", selection: $loggedAt, displayedComponents: [.hourAndMinute]).frame(minHeight: 48)
                if let err = errorMessage { Text(err).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
                Button("Delete meal", systemImage: "trash", role: .destructive) { showDeleteConfirm = true }.foregroundStyle(AtlasDesign.Ink.warning).buttonStyle(WordsStyle())
            }
            .alert("Check these amounts", isPresented: $confirmUnusual) {
                Button("Save changes") { Task { await save(confirmed: true) } }
                Button("Review amounts", role: .cancel) {}
            } message: {
                Text("One or more amounts are high for a single meal. Check for an extra digit.")
            }
            .navigationTitle("Edit meal")
            .navigationBarTitleDisplayMode(.inline)
            .presentationBackground { AtlasRoom() }
            .onChange(of: speech.transcript) { _, transcript in
                description = transcript
            }
            .onDisappear {
                speech.cancelRecording()
            }
            .sheet(item: $permissionPrompt) { prompt in
                MealPermissionPrimingView(
                    kind: prompt.kind,
                    status: prompt.status,
                    onContinue: { handlePermissionContinue(prompt) },
                    onNotNow: { permissionPrompt = nil }
                )
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving" : "Save") { Task { await save() } }.fontWeight(.semibold).disabled(isSaving || service.isEstimating)
                }
            }
            .confirmationDialog("Delete this meal?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    Task {
                        await service.deleteMeal(id: log.id, userId: userId)
                        onSaved()
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private var whatYouAte: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: AtlasDesign.Space.inset) {
                TextField("What did you eat? Foods and portions", text: $description, axis: .vertical).font(.title3).lineLimit(2...6)
                if speech.isRecording {
                    Label("Listening", systemImage: "waveform").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                } else if let speechError = speech.errorMessage {
                    Text(speechError).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning)
                }
                HStack(spacing: AtlasDesign.Space.tight) {
                    Button {
                        dismissKeyboard()
                        if speech.isRecording { speech.cancelRecording() } else { gateVoicePermission() }
                    } label: { Label(speech.isRecording ? "Stop" : "Talk", systemImage: speech.isRecording ? "stop.fill" : "mic").labelStyle(.iconOnly) }
                    .buttonStyle(ChipStyle(isOn: speech.isRecording))
                    Spacer(minLength: 0)
                    Button("Estimate with AI") {
                        dismissKeyboard()
                        Task { await runEstimate() }
                    }
                    .buttonStyle(ChipStyle(isOn: true))
                    .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || speech.isRecording)
                }
                .disabled(service.isEstimating)
            }
        }
    }

    private func gateVoicePermission() {
        let manager = MealPermissionManager.shared
        let status = manager.status(for: .voiceDictation)
        if status == .authorized {
            speech.startRecordingAuthorized()
        } else {
            permissionPrompt = MealPermissionPrompt(kind: .voiceDictation, status: status)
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
                speech.startRecordingAuthorized()
            } else {
                permissionPrompt = MealPermissionPrompt(
                    kind: prompt.kind,
                    status: MealPermissionManager.shared.status(for: prompt.kind)
                )
            }
        }
    }

    // MARK: - Nutrition

    private var nutrition: some View {
        AtlasSection("Nutrition") {
            if !aiItems.isEmpty {
                VStack(spacing: 0) {
                    ForEach(aiItems.indices, id: \.self) { index in
                        let item = aiItems[index]
                        AtlasRow(item.name, detail: "\(item.quantity.isEmpty ? "" : item.quantity + ", ")\(Int(item.protein_g.rounded())) g protein, \(Int(item.carbs_g.rounded())) g carbs, \(Int(item.fat_g.rounded())) g fat", value: "\(item.calories) kcal")
                    }
                }
            }
            VStack(spacing: 0) {
                NutrientField(label: "Energy", text: $caloriesText, unit: "kcal")
                NutrientField(label: "Protein", text: $proteinText, unit: "g")
                NutrientField(label: "Carbs", text: $carbsText, unit: "g")
                NutrientField(label: "Fat", text: $fatText, unit: "g")
                NutrientField(label: "Fiber", text: $fiberText, unit: "g")
            }
            if !aiNote.isEmpty { Text("Estimated. \(aiNote)").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
    }

    // MARK: - AI Estimate Action

    private func runEstimate() async {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        errorMessage = nil
        let est = await service.estimateNutrition(description: trimmed)
        if let est {
            withAnimation(.easeOut(duration: 0.25)) {
                caloriesText     = "\(est.calories)"
                proteinText      = MealNumbers.text(est.protein_g)
                carbsText        = MealNumbers.text(est.carbs_g)
                fatText          = MealNumbers.text(est.fat_g)
                fiberText        = MealNumbers.text(est.fiber_g)
                sugarText        = MealNumbers.text(est.sugar_g)
                sodiumText       = MealNumbers.text(est.sodium_mg)
                saturatedFatText = MealNumbers.text(est.saturated_fat_g)
                aiNote           = est.brief_note
                aiItems          = est.items
            }
        } else {
            errorMessage = service.lastEstimateError ?? "Couldn’t get an estimate. Check your connection and try again."
        }
    }

    // MARK: - Save

    private func save(confirmed: Bool = false) async {
        guard !isSaving else { return }
        guard let numbers = MealNumbers(calories: caloriesText, protein: proteinText,
                                        carbs: carbsText, fat: fatText, fiber: fiberText),
              [sugarText, sodiumText, saturatedFatText].allSatisfy({ MealNumbers.validAmount($0) }) else {
            errorMessage = "Use whole calories and nonnegative amounts for each nutrient."
            return
        }
        if numbers.unusual && !confirmed { confirmUnusual = true; return }
        isSaving = true
        defer { isSaving = false }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "Write what you ate first."; return }
        do {
            try await service.updateMeal(
                id: log.id,
                userId: userId,
                mealType: selectedMealType,
                description: trimmed,
                calories: numbers.macros.calories,
                proteinG: TypedNumber.value(proteinText),
                carbsG: TypedNumber.value(carbsText),
                fatG: TypedNumber.value(fatText),
                fiberG: TypedNumber.value(fiberText),
                sugarG: TypedNumber.value(sugarText),
                sodiumMg: TypedNumber.value(sodiumText),
                saturatedFatG: TypedNumber.value(saturatedFatText),
                aiAnalysis: aiNote.isEmpty ? nil : aiNote,
                loggedAt: loggedAt
            )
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
