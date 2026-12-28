import OSLog
import SwiftUI
import Supabase

// MARK: - WorkoutPickerSheet
// Everything that can be started: an empty session, a planned one, another kind of training, a routine, or a meal.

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
    @State private var showExercisePicker = false
    @State private var planner: Planner?
    /// Opens once the sheet above has closed.
    @State private var pendingPlan: [Exercise]?
    @State private var planned: WorkoutLoggerService?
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

    /// The planning page, empty for a description or filled with picked exercises.
    private struct Planner: Identifiable {
        let id = UUID()
        var exercises: [Exercise] = []
    }

    @Environment(\.dynamicTypeSize) private var type
    private var stores: AthleteStores? { AthleteSession.shared.stores.flatMap { $0.account == userId ? $0 : nil } }

    var body: some View {
        NavigationStack {
            AtlasPage {
                if let failedDeletion {
                    LoadRetry("Couldn’t delete \(failedDeletion.name).") { await deleteTemplate(failedDeletion) }
                } else if service.failed.contains(.templates) {
                    LoadRetry("Couldn’t load your routines.") { await service.loadTemplates(userId: userId) }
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
                        Button("New routine", systemImage: "square.and.pencil") { showCreateTemplateSheet = true }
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
            .sheet(isPresented: $showExercisePicker, onDismiss: {
                guard let picked = pendingPlan else { return }
                pendingPlan = nil
                planner = Planner(exercises: picked)
            }) {
                ExercisePicker(userId: userId, added: []) { pendingPlan = $0 }
            }
            // The session opens over the whole app, so the planner has to be gone first.
            .sheet(item: $planner, onDismiss: {
                guard let logger = planned else { return }
                planned = nil
                launch(logger)
            }) { planner in
                if let stores { SessionPlanner(stores: stores, exercises: planner.exercises) { planned = $0 } }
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
                Text("You can drag routines onto it afterwards.")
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

    @ViewBuilder private var startNow: some View {
        AtlasSection("Lift") {
            SquareGrid(columns: type.isAccessibilitySize ? 1 : 2, tall: 0.78) {
                box("Empty session", "Start now and add exercises as you train", "play", id: "start.empty") { launch(WorkoutLoggerService.open()) }
                box("Plan with Atlas", "Say what you want. Atlas picks exercises, sets and reps", "text.bubble", id: "start.plan") { planner = Planner() }
                box("Pick exercises", "Build your own session from the library", "checklist", id: "start.pick") { showExercisePicker = true }
                box("New routine", "Keep a session to use again", "list.bullet.clipboard", id: "start.routine") { showCreateTemplateSheet = true }
            }
        }
        AtlasSection("Something else") {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
            layout {
                tile("Run", WorkoutLook.symbol("run"), hint: "Time it here, or let your watch log it") { launch(WorkoutLoggerService(name: "Run", workoutType: "run")) }
                tile("Stretch", WorkoutLook.symbol("stretch"), hint: "Holds with a timer") { showStretchSheet = true }
                tile("Climb", WorkoutLook.symbol("climb"), hint: "Routes, grades and tries") {
                    climbingSessionManager.startSession(ClimbingLoggerService())
                    dismiss()
                }
                tile("Meal", "fork.knife", role: .energy, hint: "Words, a photo or a saved meal") { showMealLogSheet = true }
            }
        }
    }

    private func box(_ title: String, _ detail: String, _ symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            SquareBox(title, symbol: symbol, role: .training) { Text(detail).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
        }
        .buttonStyle(PressStyle()).accessibilityIdentifier(id)
    }

    private func tile(_ title: String, _ symbol: String, role: DotRole = .training, hint: String, action: @escaping () -> Void) -> some View {
        let layout = type.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        return Button(action: action) {
            layout {
                PartBadge(role: role, symbol: symbol, size: 54)
                Text(title).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, alignment: type.isAccessibilitySize ? .leading : .center).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).accessibilityHint(hint)
    }

    // MARK: - Templates

    /// The kinds that get their own heading. Everything else comes last.
    private let templateKinds: [(type: String, title: String)] = [("lift", "Weight training"), ("stretch", "Stretching"), ("climb", "Climbing"), ("other", "Other training")]

    @ViewBuilder private var templateList: some View {
        if service.templates.isEmpty {
            AtlasSection("Your routines") {
                Text(service.isLoading ? "Loading your routines" : "A routine keeps your exercises, sets and reps, so the next session starts with one tap.").foregroundStyle(AtlasDesign.Ink.secondary)
                if !service.isLoading { Button("Make a routine") { showCreateTemplateSheet = true }.buttonStyle(ChipStyle()) }
            }
        } else {
            ForEach(orderedTemplateGroups) { templateFolderSection($0) }
            let named = Set(templateKinds.map(\.type))
            ForEach(templateKinds, id: \.type) { kind in
                let templates = service.templates.filter { kind.type == "other" ? !named.contains($0.workout_type) : $0.workout_type == kind.type }
                if !templates.isEmpty { templateSection(kind.title, key: kind.type, templates) }
            }
            if !service.templateGroups.isEmpty { Text("Touch and hold a routine to drag it onto a folder.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary) }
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
                    Button("Choose routines", systemImage: "checklist") { groupToEdit = group }
                    Button("Delete folder", systemImage: "trash", role: .destructive) { Task { await service.deleteTemplateGroup(id: group.id) } }
                }
            }
            .padding(.horizontal, isTarget ? 12 : 0)
            .background(isTarget ? AtlasDesign.Paper.white(0.5) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .dropDestination(for: String.self) { values, _ in
                guard let rawId = values.first, let templateId = UUID(uuidString: rawId) else { return false }
                addTemplate(templateId, to: group, key: key)
                return true
            } isTargeted: { targeted in
                dropTargetGroupId = targeted ? group.id : (dropTargetGroupId == group.id ? nil : dropTargetGroupId)
                if targeted { collapsedSections.remove(key) }
            }
            if !collapsedSections.contains(key) {
                if templates.isEmpty { Text("Empty. Drag a routine here.").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary).padding(.vertical, 8) }
                ForEach(templates) { template in
                    row(template).contextMenu {
                        Button("Edit this routine", systemImage: "pencil") { templateToConfigure = template }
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
                        Button("Share this routine", systemImage: "square.and.arrow.up") { templateToShare = template }
                        Button("Edit this routine", systemImage: "pencil") { templateToConfigure = template }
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
        if logger !== sessionManager.activeLogger { logger.startTimer(at: resolvedSessionStartDate()) }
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
            Button(action: onEdit) { AtlasRow(template.name, detail: kind) }.buttonStyle(PressStyle()).accessibilityHint("Opens the routine")
            RoundAction(role: .training, label: "Start \(template.name)", symbol: "play.fill", size: 44, action: onStart)
        }
    }
}
