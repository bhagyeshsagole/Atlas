import OSLog
import SwiftUI
import Supabase

// MARK: - WorkoutPickerSheet
// Everything that can be started: a kind of training, a template, or a meal.

struct WorkoutPickerSheet: View {

    let userId: UUID
    var targetDate: Date? = nil
    var onWorkoutSaved: (() -> Void)? = nil
    var initialWorkoutType: String? = nil
    var initialTemplateId: UUID? = nil
    var initialTemplateGroupId: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(WorkoutSessionManager.self) private var sessionManager
    @Environment(ClimbingSessionManager.self) private var climbingSessionManager

    @State private var service = ExerciseService.shared
    @State private var showCreateTemplateSheet = false
    @State private var templateToConfigure: WorkoutTemplate? = nil
    @State private var showMealLogSheet = false
    @State private var templateToDelete: WorkoutTemplate? = nil
    @State private var templateToShare: WorkoutTemplate? = nil
    @State private var showDeleteAlert = false
    @State private var showQuickStartSheet = false
    @State private var showStretchSheet = false
    @State private var pendingStretchLogger: WorkoutLoggerService? = nil
    @State private var collapsedSections: Set<String> = []
    @State private var handledInitialRoute = false
    @State private var showCreateGroup = false
    @State private var newGroupName = ""
    @State private var groupToEdit: TemplateGroup? = nil
    @State private var dropTargetGroupId: UUID? = nil
    @State private var failedDeletion: WorkoutTemplate?
    @State private var deletingTemplate = false
    @State private var groupErrorMessage: String? = nil

    var body: some View {
        NavigationStack {
            AtlasPage {
                if let failedDeletion {
                    LoadRetry("Couldn’t delete \(failedDeletion.name).") { await deleteTemplate(failedDeletion) }
                } else if service.failed.contains(.templates) {
                    LoadRetry("Couldn’t load templates.") { await service.loadTemplates(userId: userId) }
                }
                if initialTemplateGroupId == nil { startNow }
                templateList
                if initialTemplateGroupId != nil { startNow }
            }
            .navigationTitle(targetDate.map { "Log for \(Words.day($0).lowercasedFirst)" } ?? "Start training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Add", systemImage: "plus") {
                        Button("New template", systemImage: "square.and.pencil") { showCreateTemplateSheet = true }
                        Button("New folder", systemImage: "folder.badge.plus") {
                            newGroupName = ""
                            showCreateGroup = true
                        }
                    }
                }
            }
            .task {
                await service.loadTemplates(userId: userId)
                handleInitialRouteIfNeeded()
            }
            .alert(
                "Delete \"\(templateToDelete?.name ?? "")\"?",
                isPresented: $showDeleteAlert
            ) {
                Button("Delete", role: .destructive) {
                    guard let t = templateToDelete else { return }
                    Task { await deleteTemplate(t) }
                    templateToDelete = nil
                }
                Button("Cancel", role: .cancel) { templateToDelete = nil }
            } message: {
                Text("This cannot be undone.")
            }
            .sheet(isPresented: $showCreateTemplateSheet) {
                CreateTemplateView(userId: userId) { template in
                    templateToConfigure = template
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .sheet(isPresented: $showQuickStartSheet) {
                QuickStartSessionSheet(userId: userId) { logger in
                    launch(logger)
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showMealLogSheet) {
                MealLogSheet(userId: userId) {}
                    .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .sheet(isPresented: $showStretchSheet, onDismiss: {
                if let logger = pendingStretchLogger {
                    pendingStretchLogger = nil
                    launch(logger)
                }
            }) {
                StretchQuickStartSheet(userId: userId) { logger in
                    pendingStretchLogger = logger
                    showStretchSheet = false
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $templateToShare) { template in
                ShareTemplateSheet(
                    templateId: template.id.uuidString.lowercased(),
                    templateName: template.name
                )
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .sheet(item: $groupToEdit) { group in
                TemplateGroupEditorSheet(group: group, userId: userId)
                    .presentationBackground { AtlasRoom(isCalm: true) }
            }
            .alert("New folder", isPresented: $showCreateGroup) {
                TextField("Such as Push, pull, legs", text: $newGroupName)
                Button("Create") {
                    let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    Task {
                        if let group = await service.createTemplateGroup(name: name, userId: userId) {
                            collapsedSections.remove("folder-\(group.id.uuidString)")
                        } else {
                            groupErrorMessage = service.templateGroupError
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can drag templates onto it afterwards.")
            }
            .alert(
                "Couldn’t save the folder",
                isPresented: Binding(
                    get: { groupErrorMessage != nil },
                    set: { if !$0 { groupErrorMessage = nil } }
                )
            ) {
                Button("OK") { groupErrorMessage = nil }
            } message: {
                Text(groupErrorMessage ?? "Try again.")
            }
            .navigationDestination(item: $templateToConfigure) { template in
                TemplateDetailView(templateId: template.id, userId: userId)
            }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    // MARK: - Start now

    private var startNow: some View {
        AtlasSection(initialTemplateGroupId == nil ? "New session" : "Without a template") {
            VStack(spacing: 0) {
                start("Weight training", "Pick exercises or describe the session", "lift") { showQuickStartSheet = true }
                start("Run", "Time it here, or let your watch log it", "run") { launch(WorkoutLoggerService(name: "Run", workoutType: "run")) }
                start("Stretching", "Holds with a timer", "stretch") { showStretchSheet = true }
                start("Climbing", "Routes, grades and tries", "climb") {
                    climbingSessionManager.startSession(ClimbingLoggerService())
                    dismiss()
                }
                Button { showMealLogSheet = true } label: { AtlasRow("Meal", detail: "Words, a photo or a saved meal", opens: true) { PartBadge(role: .energy, symbol: "fork.knife", size: 40) } }.buttonStyle(PressStyle())
            }
        }
    }

    private func start(_ title: String, _ detail: String, _ type: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { AtlasRow(title, detail: detail, opens: true) { PartBadge(role: .training, symbol: WorkoutLook.symbol(type), size: 40) } }.buttonStyle(PressStyle())
    }

    // MARK: - Templates

    /// The kinds that get their own heading. Everything else comes last.
    private let templateKinds: [(type: String, title: String)] = [("lift", "Weight training"), ("stretch", "Stretching"), ("climb", "Climbing"), ("other", "Other training")]

    @ViewBuilder private var templateList: some View {
        if service.templates.isEmpty {
            AtlasSection("Templates") {
                Text(service.isLoading ? "Loading your templates" : "A template keeps your exercises, so the next session starts with one tap.").foregroundStyle(AtlasDesign.Ink.secondary)
                if !service.isLoading { Button("Make a template") { showCreateTemplateSheet = true }.buttonStyle(ChipStyle()) }
            }
        } else {
            ForEach(orderedTemplateGroups) { templateFolderSection($0) }
            let named = Set(templateKinds.map(\.type))
            ForEach(templateKinds, id: \.type) { kind in
                let templates = service.templates.filter { kind.type == "other" ? !named.contains($0.workout_type) : $0.workout_type == kind.type }
                if !templates.isEmpty { templateSection(kind.title, key: kind.type, templates) }
            }
            if !service.templateGroups.isEmpty { Text("Touch and hold a template to drag it onto a folder.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
    }

    private var orderedTemplateGroups: [TemplateGroup] {
        guard let initialTemplateGroupId,
              let selected = service.templateGroups.first(where: { $0.id == initialTemplateGroupId }) else {
            return service.templateGroups
        }
        return [selected] + service.templateGroups.filter { $0.id != initialTemplateGroupId }
    }

    private func toggle(_ key: String) {
        withAnimation(.smooth(duration: 0.2)) { if collapsedSections.remove(key) == nil { collapsedSections.insert(key) } }
    }

    private func heading(_ title: String, count: Int, key: String, isFolder: Bool = false) -> some View {
        Button { toggle(key) } label: {
            HStack(spacing: 8) {
                if isFolder { Image(systemName: "folder") }
                Text(title).font(AtlasDesign.TypeStyle.heading)
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(AtlasDesign.Ink.secondary)
                Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(AtlasDesign.Ink.secondary).rotationEffect(.degrees(collapsedSections.contains(key) ? -90 : 0))
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(.isHeader).accessibilityValue(collapsedSections.contains(key) ? "Closed" : "Open")
    }

    private func templateFolderSection(_ group: TemplateGroup) -> some View {
        let templates = service.templates(in: group), key = "folder-\(group.id.uuidString)", isTarget = dropTargetGroupId == group.id
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                heading(group.name, count: templates.count, key: key, isFolder: true)
                OptionsMenu("Options for \(group.name)") {
                    Button("Choose templates", systemImage: "checklist") { groupToEdit = group }
                    Button("Delete folder", systemImage: "trash", role: .destructive) { Task { await service.deleteTemplateGroup(id: group.id) } }
                }
            }
            .padding(.horizontal, isTarget ? 12 : 0)
            .background(isTarget ? Color.white.opacity(0.5) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .dropDestination(for: String.self) { values, _ in
                guard let rawId = values.first, let templateId = UUID(uuidString: rawId) else { return false }
                addTemplate(templateId, to: group, key: key)
                return true
            } isTargeted: { targeted in
                dropTargetGroupId = targeted ? group.id : (dropTargetGroupId == group.id ? nil : dropTargetGroupId)
                if targeted { collapsedSections.remove(key) }
            }
            if !collapsedSections.contains(key) {
                if templates.isEmpty { Text("Empty. Drag a template here.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).padding(.vertical, 8) }
                ForEach(templates) { template in
                    row(template).contextMenu {
                        Button("Edit template", systemImage: "pencil") { templateToConfigure = template }
                        Button("Remove from \(group.name)", systemImage: "folder.badge.minus", role: .destructive) { removeTemplate(template.id, from: group) }
                    }
                }
            }
        }
    }

    private func templateSection(_ title: String, key: String, _ templates: [WorkoutTemplate]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(title, count: templates.count, key: key)
            if !collapsedSections.contains(key) {
                ForEach(templates) { template in
                    row(template).contextMenu {
                        if !service.templateGroups.isEmpty {
                            Menu("Add to a folder", systemImage: "folder.badge.plus") {
                                ForEach(service.templateGroups) { folder in Button(folder.name) { addTemplate(template.id, to: folder, key: "folder-\(folder.id.uuidString)") } }
                            }
                        }
                        Button("Share template", systemImage: "square.and.arrow.up") { templateToShare = template }
                        Button("Edit template", systemImage: "pencil") { templateToConfigure = template }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            templateToDelete = template
                            showDeleteAlert = true
                        }
                    }
                }
            }
        }
    }

    private func row(_ template: WorkoutTemplate) -> some View {
        TemplateLine(template: template, onEdit: { templateToConfigure = template }, onStart: { startTemplate(template) })
            .draggable(template.id.uuidString.lowercased()) {
                Label(template.name, systemImage: WorkoutLook.symbol(template.workout_type)).font(.headline).foregroundStyle(AtlasDesign.Ink.primary).padding(12).background(Theme.background, in: Capsule())
            }
    }

    private func addTemplate(_ templateId: UUID, to group: TemplateGroup, key: String) {
        collapsedSections.remove(key)
        Task {
            let saved = await service.setTemplate(templateId, in: group.id, included: true)
            if !saved { groupErrorMessage = service.templateGroupError }
        }
    }

    private func removeTemplate(_ templateId: UUID, from group: TemplateGroup) {
        Task {
            let saved = await service.setTemplate(templateId, in: group.id, included: false)
            if !saved { groupErrorMessage = service.templateGroupError }
        }
    }

    // MARK: - Start Template

    private func handleInitialRouteIfNeeded() {
        guard !handledInitialRoute else { return }
        handledInitialRoute = true

        if let initialTemplateId,
           let template = service.templates.first(where: { $0.id == initialTemplateId }) {
            startTemplate(template)
            return
        }

        if let initialTemplateGroupId,
           service.templateGroups.contains(where: { $0.id == initialTemplateGroupId }) {
            collapsedSections = Set(
                service.templateGroups
                    .filter { $0.id != initialTemplateGroupId }
                    .map { "folder-\($0.id.uuidString)" }
            )
            collapsedSections.formUnion(templateKinds.map(\.type))
            return
        }

        switch initialWorkoutType {
        case "lift":
            showQuickStartSheet = true
        case "stretch":
            showStretchSheet = true
        case "climb":
            climbingSessionManager.startSession(ClimbingLoggerService())
            dismiss()
        case "run":
            launch(WorkoutLoggerService(name: "Run", workoutType: "run"))
        default:
            break
        }
    }

    private func startTemplate(_ template: WorkoutTemplate) {
        let logger = WorkoutLoggerService(
            name: template.name,
            workoutType: template.workout_type,
            workoutSubtype: template.workout_subtype,
            templateId: template.id
        )
        launch(logger)
    }

    private func deleteTemplate(_ template: WorkoutTemplate) async {
        guard !deletingTemplate else { return }
        deletingTemplate = true
        defer { deletingTemplate = false }
        do {
            try await service.delete(template.id)
            failedDeletion = nil
            await service.loadTemplates(userId: userId)
        } catch {
            failedDeletion = template
        }
    }

    private func launch(_ logger: WorkoutLoggerService) {
        logger.startTimer(at: resolvedSessionStartDate())
        sessionManager.startSession(logger)
        dismiss()
        // Load exercises after session opens so the UI appears instantly
        if let tid = logger.templateId {
            Task { await logger.loadTemplateExercises(templateId: tid, userId: userId) }
        }
    }

    private func resolvedSessionStartDate() -> Date? {
        guard let targetDate else { return nil }
        let calendar = Calendar.current
        let now = Date()
        let dayStart = calendar.startOfDay(for: targetDate)
        let timeParts = calendar.dateComponents([.hour, .minute, .second], from: now)
        return calendar.date(
            bySettingHour: timeParts.hour ?? 12,
            minute: timeParts.minute ?? 0,
            second: timeParts.second ?? 0,
            of: dayStart
        )
    }

}

/// A template: tap it to change it, tap the round button to start.
struct TemplateLine: View {
    let template: WorkoutTemplate
    let onEdit: () -> Void
    let onStart: () -> Void

    private var kind: String {
        [WorkoutLook.group(template.workout_type), template.workout_subtype?.split(separator: "_").joined(separator: " ").capitalized].compactMap(\.self).joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onEdit) { AtlasRow(template.name, detail: kind) }.buttonStyle(PressStyle()).accessibilityHint("Opens the template")
            RoundAction(role: .training, label: "Start \(template.name)", symbol: "play.fill", size: 44, action: onStart)
        }
    }
}

// MARK: - QuickStartSessionSheet
// Two ways into a lift session: pick the exercises, or describe the session.

private struct QuickStartSessionSheet: View {
    let userId: UUID
    let onReady: (WorkoutLoggerService) -> Void

    @Environment(\.dismiss) private var dismiss

    // AI path
    @State private var showAIPath = false
    @State private var aiPrompt: String = ""
    @State private var isGenerating = false
    @State private var generatedExercises: [ParsedExercise] = []
    @State private var aiError: String? = nil
    @State private var isStarting = false
    @State private var startFailed = false
    @State private var showAIExercisePicker = false   // add exercise to AI list

    // Manual path
    @State private var showExercisePicker = false
    @State private var selectedExercises: [Exercise] = []

    private func remove(_ name: String, action: @escaping () -> Void) -> some View {
        Button("Remove \(name)", systemImage: "xmark") { withAnimation(.smooth(duration: 0.2)) { action() } }.labelStyle(TapIcon()).foregroundStyle(AtlasDesign.Ink.secondary).buttonStyle(PressStyle())
    }

    private var canGenerate: Bool {
        !aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }

    var body: some View {
        NavigationStack {
            AtlasPage {
                if !showAIPath && selectedExercises.isEmpty {
                    VStack(spacing: 0) {
                        Button {
                            AppLogger.workout.debug("[CreateTemplate] Path: Manual")
                            showExercisePicker = true
                        } label: { AtlasRow("Pick exercises", detail: "From the library or your own", opens: true) { PartBadge(role: .training, symbol: "list.bullet", size: 40) } }
                        Button {
                            AppLogger.workout.debug("[CreateTemplate] Path: AI")
                            withAnimation(.smooth(duration: 0.2)) { showAIPath = true }
                        } label: { AtlasRow("Describe the session", detail: "AI suggests exercises, and you change what you like", opens: true) { PartBadge(role: .training, symbol: "text.alignleft", size: 40) } }
                    }
                    .buttonStyle(PressStyle())
                } else if showAIPath {
                    describe
                    if !generatedExercises.isEmpty { suggested }
                } else {
                    picked
                }
            }
            .navigationTitle("Weight training")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(showAIPath || !selectedExercises.isEmpty ? "Back" : "Cancel") {
                        if showAIPath {
                            withAnimation { showAIPath = false; generatedExercises = []; aiError = nil }
                        } else if !selectedExercises.isEmpty {
                            selectedExercises = []
                        } else {
                            dismiss()
                        }
                    }
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(userId: userId) { exercise in
                    if !selectedExercises.contains(where: { $0.id == exercise.id }) {
                        withAnimation { selectedExercises.append(exercise) }
                    }
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
            // AI path: add exercise to generated list
            .sheet(isPresented: $showAIExercisePicker) {
                ExercisePicker(userId: userId) { exercise in
                    let alreadyIn = generatedExercises.contains { $0.name.lowercased() == exercise.name.lowercased() }
                    if !alreadyIn {
                        let sets = (1...3).map { ParsedSet(setNumber: $0, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false) }
                        withAnimation { generatedExercises.append(ParsedExercise(name: exercise.name, muscleGroup: exercise.muscle_group, sets: sets)) }
                    }
                }
                .presentationBackground { AtlasRoom(isCalm: true) }
            }
        }
    }

    // MARK: - Described

    private var describe: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: 16) {
                TextField("Such as a heavy chest and triceps day, 45 minutes", text: $aiPrompt, axis: .vertical).font(.title3).lineLimit(2...6)
                if let aiError { Text(aiError).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
                HStack {
                    Spacer()
                    Button(isGenerating ? "Thinking" : generatedExercises.isEmpty ? "Suggest exercises" : "Suggest again") { Task { await generateExercises() } }.buttonStyle(ChipStyle(isOn: true)).disabled(!canGenerate)
                }
            }
        }
    }

    private var suggested: some View {
        VStack(alignment: .leading, spacing: 16) {
            AtlasSection("Exercises") {
                VStack(spacing: 0) { ForEach($generatedExercises) { $ex in ParsedExerciseRow(exercise: $ex) { generatedExercises.removeAll { $0.id == ex.id } } } }
            } more: { Button("Add") { showAIExercisePicker = true } }

            if startFailed {
                Text("Couldn’t add all the exercises. Your list is unchanged. Check your connection and try again.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning)
            }
            if let stores = AthleteSession.shared.stores, stores.account == userId {
                DisclosureGroup("Less time today") {
                    SessionCut(items: generatedExercises.map { exercise in
                        let movement = Movement(name: exercise.name, muscle: exercise.muscleGroup, category: "")
                        return .init(id: exercise.id, name: exercise.name, isCompound: movement.pattern.isCompound,
                                     sets: max(1, exercise.sets.count), rest: 90)
                    }) { kept in
                        generatedExercises = generatedExercises.compactMap { exercise in
                            guard let item = kept.first(where: { $0.id == exercise.id }) else { return nil }
                            var result = exercise
                            result.sets = Array(exercise.sets.prefix(item.sets))
                            return result
                        }
                    }
                }
                SessionOverlap(stores: stores, movements: generatedExercises.map { Movement(name: $0.name, muscle: $0.muscleGroup, category: "") })
            }
            Button(isStarting ? "Starting" : "Start session") { Task { await startAISession() } }
                .buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isStarting)).disabled(generatedExercises.isEmpty || isStarting).interactiveDismissDisabled(isStarting)
        }
    }

    // MARK: - Picked by hand

    private var picked: some View {
        VStack(alignment: .leading, spacing: 16) {
            AtlasSection("Exercises") {
                VStack(spacing: 0) {
                    ForEach(selectedExercises) { ex in
                        HStack(spacing: 0) {
                            AtlasRow(ex.name, detail: ex.muscle_group.athleteTitle)
                            remove(ex.name) { selectedExercises.removeAll { $0.id == ex.id } }
                        }
                    }
                }
            } more: { Button("Add") { showExercisePicker = true } }

            if let stores = AthleteSession.shared.stores, stores.account == userId {
                if !selectedExercises.isEmpty {
                    DisclosureGroup("Less time today") {
                        Text("Uses your last set count, or one set for a new exercise.")
                        SessionCut(items: selectedExercises.map {
                            SessionCut.item($0, sets: stores.strength.plan(for: $0.id).last.count, strength: stores.strength)
                        }) { kept in
                            let ids = Set(kept.map(\.id))
                            selectedExercises.removeAll { !ids.contains($0.id) }
                        }
                    }
                }
                SessionOverlap(stores: stores, movements: selectedExercises.map { Movement(name: $0.name, muscle: $0.muscle_group, category: $0.category) })
            }
            Button("Start session") { Task { await startManualSession() } }.buttonStyle(AtlasActionStyle(emphasis: .primary)).disabled(selectedExercises.isEmpty)
        }
    }

    // MARK: - Actions

    private func generateExercises() async {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        let prompt = aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        aiError = nil
        isGenerating = true
        defer { isGenerating = false }

        guard let parsed = await WorkoutParserService.shared.parseLiftTemplatePrompt(prompt),
              !parsed.exercises.isEmpty else {
            aiError = "No exercises came back. Add a little more detail and try again."
            return
        }
        withAnimation(.easeOut(duration: 0.3)) { generatedExercises = parsed.exercises }
    }

    private func startAISession() async {
        guard !isStarting, !generatedExercises.isEmpty else { return }
        isStarting = true
        defer { isStarting = false }

        let logger = WorkoutLoggerService(name: "Custom Workout", workoutType: "lift")
        startFailed = false
        do {
            try await logger.add(generatedExercises, for: userId)
        } catch {
            startFailed = true
            return
        }
        dismiss()
        onReady(logger)
    }

    private func startManualSession() async {
        let logger = WorkoutLoggerService(name: "Custom Workout", workoutType: "lift")
        for ex in selectedExercises {
            await logger.addExercise(ex, userId: userId)
        }
        dismiss()
        onReady(logger)
    }
}
