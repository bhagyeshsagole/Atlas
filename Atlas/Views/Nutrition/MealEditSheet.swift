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
    @State private var showDeleteConfirm = false
    @State private var errorMessage: String? = nil
    @State private var permissionPrompt: MealPermissionPrompt?

    private let mealTypes: [(id: String, label: String)] = [
        ("breakfast",    "Breakfast"),
        ("lunch",        "Lunch"),
        ("dinner",       "Dinner"),
        ("snack",        "Snack"),
        ("pre_workout",  "Pre-WO"),
        ("post_workout", "Post-WO"),
    ]

    init(log: FoodLog, userId: UUID, onSaved: @escaping () -> Void) {
        self.log    = log
        self.userId = userId
        self.onSaved = onSaved
        _selectedMealType = State(initialValue: log.meal_type)
        _description      = State(initialValue: log.description)
        _caloriesText     = State(initialValue: log.calories.map(String.init) ?? "")
        _proteinText      = State(initialValue: log.protein_g.map { String(Int($0)) } ?? "")
        _carbsText        = State(initialValue: log.carbs_g.map { String(Int($0)) } ?? "")
        _fatText          = State(initialValue: log.fat_g.map { String(Int($0)) } ?? "")
        _fiberText        = State(initialValue: log.fiber_g.map { String(Int($0)) } ?? "")
        _sugarText        = State(initialValue: log.sugar_g.map { String(Int($0)) } ?? "")
        _sodiumText       = State(initialValue: log.sodium_mg.map { String(Int($0)) } ?? "")
        _saturatedFatText = State(initialValue: log.saturated_fat_g.map { String(Int($0)) } ?? "")
        _aiNote           = State(initialValue: log.ai_analysis ?? "")
        _loggedAt         = State(initialValue: log.loggedAtDate ?? Date())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    Spacer().frame(height: Theme.Spacing.xs)
                    mealTypePicker
                    descriptionCard
                    if service.isEstimating {
                        estimateLoadingCard
                    } else {
                        nutritionCard
                    }
                    timeCard
                    if let err = errorMessage {
                        Text(err)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.readinessRed)
                            .padding(.horizontal)
                    }
                    deleteButton
                    Spacer().frame(height: 80)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Edit Meal")
            .navigationBarTitleDisplayMode(.inline)
            .presentationBackground(Theme.background)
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
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { Task { await save() } } label: {
                        if isSaving || service.isEstimating {
                            ProgressView().tint(Theme.accent)
                        } else {
                            Text("Save").font(Theme.Font.headline)
                        }
                    }
                    .disabled(isSaving || service.isEstimating)
                    .tint(Theme.accent)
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
                    .background(
                        Capsule().fill(selectedMealType == meal.id
                            ? Theme.accent.opacity(0.22)
                            : Color.white.opacity(0.06))
                    )
                    .overlay(
                        Capsule().stroke(selectedMealType == meal.id
                            ? Theme.accent.opacity(0.5)
                            : Color.clear, lineWidth: 1)
                    )
                }
            }
            .padding(.horizontal, 2)
        }
    }

    // MARK: - Description Card

    private var descriptionCard: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("WHAT DID YOU EAT?")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                TextField("e.g. chicken breast 250g with rice", text: $description, axis: .vertical)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textPrimary)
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
                            gateVoicePermission()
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
                    .disabled(description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || service.isEstimating || speech.isRecording)
                }
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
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

    // MARK: - Nutrition Card

    private var nutritionCard: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack {
                    Text("NUTRITION")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Spacer()
                    if !aiNote.isEmpty {
                        Label("AI filled", systemImage: "sparkles")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.accent.opacity(0.7))
                    }
                }
                if !aiItems.isEmpty {
                    aiItemsTable
                    Divider().background(Theme.textSecondary.opacity(0.12))
                }
                HStack(spacing: Theme.Spacing.sm) {
                    macroField("Calories", text: $caloriesText, unit: "kcal", color: Theme.metricCalories)
                    macroField("Protein",  text: $proteinText,  unit: "g",    color: Theme.metricProtein)
                }
                HStack(spacing: Theme.Spacing.sm) {
                    macroField("Carbs", text: $carbsText, unit: "g", color: Theme.metricCarbs)
                    macroField("Fat",   text: $fatText,   unit: "g", color: Theme.metricFat)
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

    // MARK: - AI Items Breakdown Table

    private var aiItemsTable: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Text("Item").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary).frame(width: 120, alignment: .leading)
                    Text("Qty").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary).frame(width: 52, alignment: .trailing)
                    Text("Cal").font(Theme.Font.micro).foregroundStyle(Theme.metricCalories).frame(width: 44, alignment: .trailing)
                    Text("Pro").font(Theme.Font.micro).foregroundStyle(Theme.metricProtein).frame(width: 40, alignment: .trailing)
                    Text("Carbs").font(Theme.Font.micro).foregroundStyle(Theme.metricCarbs).frame(width: 44, alignment: .trailing)
                    Text("Fat").font(Theme.Font.micro).foregroundStyle(Theme.metricFat).frame(width: 36, alignment: .trailing)
                }
                .padding(.bottom, 2)

                Divider().background(Theme.textSecondary.opacity(0.15))

                ForEach(aiItems.indices, id: \.self) { idx in
                    let item = aiItems[idx]
                    HStack(spacing: 0) {
                        Text(item.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .frame(width: 120, alignment: .leading)
                        Text(item.quantity)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 52, alignment: .trailing)
                        Text("\(item.calories)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.metricCalories)
                            .frame(width: 44, alignment: .trailing)
                        Text(String(format: "%.0fg", item.protein_g))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.metricProtein)
                            .frame(width: 40, alignment: .trailing)
                        Text(String(format: "%.0fg", item.carbs_g))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.metricCarbs)
                            .frame(width: 44, alignment: .trailing)
                        Text(String(format: "%.0fg", item.fat_g))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.metricFat)
                            .frame(width: 36, alignment: .trailing)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    // MARK: - Estimating Card

    private var estimateLoadingCard: some View {
        GlassEffectContainer {
            HStack(spacing: Theme.Spacing.sm) {
                ProgressView()
                    .tint(Theme.accentSecondary)
                    .scaleEffect(0.95)
                Text("Estimating nutrition...")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.accentSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Time Card

    private var timeCard: some View {
        GlassEffectContainer {
            HStack(spacing: Theme.Spacing.md) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("TIME LOGGED")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Text("Or drag the time label in the timeline.")
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary.opacity(0.6))
                }
                Spacer()
                DatePicker("", selection: $loggedAt, displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                    .tint(Theme.accent)
                    .colorScheme(.dark)
            }
            .padding(Theme.Spacing.md)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    // MARK: - Delete Button

    private var deleteButton: some View {
        Button { showDeleteConfirm = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .medium))
                Text("Delete Meal")
                    .font(Theme.Font.rounded(15, weight: .semibold))
            }
            .foregroundStyle(Theme.readinessRed)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                Theme.readinessRed.opacity(0.1),
                in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Macro Field

    private func macroField(_ label: String, text: Binding<String>, unit: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Text(label).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                Text(unit).font(Theme.Font.micro).foregroundStyle(color.opacity(0.7))
            }
            TextField("0", text: text)
                .keyboardType(.numberPad)
                .font(Theme.Font.rounded(18, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .tint(color)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .frame(maxWidth: .infinity)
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
                proteinText      = String(format: "%.0f", est.protein_g)
                carbsText        = String(format: "%.0f", est.carbs_g)
                fatText          = String(format: "%.0f", est.fat_g)
                fiberText        = String(format: "%.0f", est.fiber_g)
                sugarText        = String(format: "%.0f", est.sugar_g)
                sodiumText       = String(format: "%.0f", est.sodium_mg)
                saturatedFatText = String(format: "%.0f", est.saturated_fat_g)
                aiNote           = est.brief_note
                aiItems          = est.items
            }
        } else {
            errorMessage = service.lastEstimateError ?? "Could not estimate. Check your connection and try again."
        }
    }

    // MARK: - Save

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { errorMessage = "Description can't be empty."; return }
        do {
            try await service.updateMeal(
                id: log.id,
                userId: userId,
                mealType: selectedMealType,
                description: trimmed,
                calories: Int(caloriesText),
                proteinG: Double(proteinText),
                carbsG: Double(carbsText),
                fatG: Double(fatText),
                fiberG: Double(fiberText),
                sugarG: Double(sugarText),
                sodiumMg: Double(sodiumText),
                saturatedFatG: Double(saturatedFatText),
                aiAnalysis: aiNote.isEmpty ? nil : aiNote,
                loggedAt: loggedAt
            )
            onSaved()
            dismiss()
        } catch {
            errorMessage = "Failed to save. Please try again."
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
