import OSLog
import SwiftUI
import Supabase

// MARK: - WorkoutPickerSheet
// Screen 1: Choose a template, start a custom session, or log a run.
// Presents WorkoutLoggerService as a full-screen sheet after selection.

private enum LogTab: String, CaseIterable {
    case log       = "Log"
    case templates = "Templates"
    case create    = "Create"
}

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
    @State private var selectedTab: LogTab = .log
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
    @State private var groupErrorMessage: String? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // ── Tab Picker ────────────────────────────────────────────
                Picker("", selection: $selectedTab) {
                    ForEach(LogTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.top, Theme.Spacing.sm)
                .padding(.bottom, Theme.Spacing.xs)

                // ── Tab Content ───────────────────────────────────────────
                ScrollView {
                    VStack(spacing: Theme.Spacing.lg) {
                        Spacer().frame(height: Theme.Spacing.xs)

                        switch selectedTab {
                        case .log:
                            logTabContent
                        case .templates:
                            templatesTabContent
                        case .create:
                            createTabContent
                        }

                        Spacer().frame(height: Theme.Spacing.xxl)
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                }
            }
            .atlasBackground()
            .navigationTitle("Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Cancel") { dismiss() }
                        .tint(Theme.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            withAnimation { selectedTab = .create }
                            showCreateTemplateSheet = true
                        } label: {
                            Label("New Template", systemImage: "plus.rectangle")
                        }
                        Button {
                            newGroupName = ""
                            showCreateGroup = true
                        } label: {
                            Label("New Workout Group", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .tint(Theme.accent)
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
                .presentationBackground(Theme.background)
            }
            .sheet(isPresented: $showQuickStartSheet) {
                QuickStartSessionSheet(userId: userId) { logger in
                    launch(logger)
                }
                .presentationBackground(Theme.background)
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showMealLogSheet) {
                MealLogSheet(userId: userId) {}
                    .presentationBackground(Theme.background)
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
                .presentationBackground(Theme.background)
                .presentationDetents([.medium, .large])
            }
            .sheet(item: $templateToShare) { template in
                ShareTemplateSheet(
                    templateId: template.id.uuidString.lowercased(),
                    templateName: template.name
                )
                .presentationBackground(Theme.background)
            }
            .sheet(item: $groupToEdit) { group in
                TemplateGroupEditorSheet(group: group, userId: userId)
                    .presentationBackground(Theme.background)
            }
            .alert("New Workout Group", isPresented: $showCreateGroup) {
                TextField("e.g. Push / Pull / Legs", text: $newGroupName)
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
                Text("This creates an empty folder. Touch and hold any existing template, then drag it onto the folder.")
            }
            .alert(
                "Couldn't Save Folder",
                isPresented: Binding(
                    get: { groupErrorMessage != nil },
                    set: { if !$0 { groupErrorMessage = nil } }
                )
            ) {
                Button("OK") { groupErrorMessage = nil }
            } message: {
                Text(groupErrorMessage ?? "Please try again.")
            }
            .navigationDestination(item: $templateToConfigure) { template in
                TemplateDetailView(templateId: template.id, userId: userId)
            }
        }
    }

    // MARK: - Tab: Log (workout + meal)

    private var logTabContent: some View {
        VStack(spacing: Theme.Spacing.sm) {
            quickStartCard(
                icon: "dumbbell.fill",
                title: "Log Weight Training",
                subtitle: "Start a blank or AI-built lifting session",
                color: Theme.accentLifting
            ) {
                showQuickStartSheet = true
            }

            quickStartCard(
                icon: "figure.flexibility",
                title: "Log Stretching",
                subtitle: "Mobility, yoga, and recovery holds",
                color: Theme.accentStretching
            ) {
                showStretchSheet = true
            }

            quickStartCard(
                icon: "figure.climbing",
                title: "Log Rock Climbing",
                subtitle: "Track climbs and grades",
                color: Theme.accentClimbing
            ) {
                let logger = ClimbingLoggerService()
                climbingSessionManager.startSession(logger)
                dismiss()
            }

            quickStartCard(
                icon: "fork.knife",
                title: "Log a Meal",
                subtitle: "Track calories and macros",
                color: Theme.accent
            ) {
                showMealLogSheet = true
            }
        }
    }

    // MARK: - Tab: Templates

    private struct SectionConfig {
        let type: String
        let title: String
        let icon: String
        let accent: Color
    }

    private let templateSections: [SectionConfig] = [
        SectionConfig(type: "lift",    title: "Weight Training", icon: "dumbbell.fill",      accent: Theme.accentLifting),
        SectionConfig(type: "stretch", title: "Stretching",      icon: "figure.flexibility", accent: Theme.accentStretching),
        SectionConfig(type: "climb",   title: "Rock Climbing",   icon: "figure.climbing",    accent: Theme.accentClimbing),
    ]

    private var templatesTabContent: some View {
        VStack(spacing: Theme.Spacing.sm) {
            if service.isLoading && service.templates.isEmpty {
                ProgressView()
                    .tint(Theme.accent)
                    .padding(.vertical, Theme.Spacing.lg)
                    .frame(maxWidth: .infinity)
            } else if service.templates.isEmpty {
                emptyTemplatesState
            } else {
                if !service.templateGroups.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: "hand.draw.fill")
                        Text("Touch and hold a template, then drag it onto a folder")
                    }
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.xs)
                    .padding(.bottom, Theme.Spacing.xs)
                }

                ForEach(orderedTemplateGroups) { group in
                    templateFolderSection(group)
                }

                ForEach(templateSections, id: \.type) { sec in
                    let group = service.templates.filter { $0.workout_type == sec.type }
                    if !group.isEmpty {
                        templateSectionView(config: sec, templates: group)
                    }
                }

                // Catch-all: anything not explicitly sectioned above
                let knownTypes = Set(templateSections.map(\.type))
                let others = service.templates.filter { !knownTypes.contains($0.workout_type) }
                if !others.isEmpty {
                    templateSectionView(
                        config: SectionConfig(type: "other", title: "Other Workouts", icon: "figure.mixed.cardio", accent: Theme.textSecondary),
                        templates: others
                    )
                }
            }
        }
    }

    private var orderedTemplateGroups: [TemplateGroup] {
        guard let initialTemplateGroupId,
              let selected = service.templateGroups.first(where: { $0.id == initialTemplateGroupId }) else {
            return service.templateGroups
        }
        return [selected] + service.templateGroups.filter { $0.id != initialTemplateGroupId }
    }

    @ViewBuilder
    private func templateFolderSection(_ group: TemplateGroup) -> some View {
        let templates = service.templates(in: group)
        let key = "folder-\(group.id.uuidString)"
        let isCollapsed = collapsedSections.contains(key)
        let isDropTarget = dropTargetGroupId == group.id

        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.md) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if isCollapsed { collapsedSections.remove(key) }
                        else { collapsedSections.insert(key) }
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.md) {
                        Image(systemName: isDropTarget ? "folder.fill.badge.plus" : "folder.fill")
                            .font(.system(size: 25, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .symbolEffect(.bounce, value: isDropTarget)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name)
                                .font(Theme.Font.headline)
                                .foregroundStyle(Theme.textPrimary)
                                .lineLimit(1)
                            Text(templates.isEmpty ? "Drop templates here" : "\(templates.count) template\(templates.count == 1 ? "" : "s")")
                                .font(Theme.Font.caption)
                                .foregroundStyle(isDropTarget ? Theme.textPrimary : Theme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Menu {
                    Button { groupToEdit = group } label: {
                        Label("Manage Templates", systemImage: "checklist")
                    }
                    Button(role: .destructive) {
                        Task { await service.deleteTemplateGroup(id: group.id) }
                    } label: {
                        Label("Delete Folder", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(Theme.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .fill(Theme.textPrimary.opacity(isDropTarget ? 0.16 : 0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous)
                    .stroke(Theme.textPrimary.opacity(isDropTarget ? 0.75 : 0.12), lineWidth: isDropTarget ? 2 : 1)
            )
            .scaleEffect(isDropTarget ? 1.015 : 1)
            .animation(.easeInOut(duration: 0.16), value: isDropTarget)
            .dropDestination(for: String.self) { values, _ in
                guard let rawId = values.first, let templateId = UUID(uuidString: rawId) else { return false }
                addTemplate(templateId, to: group, key: key)
                return true
            } isTargeted: { targeted in
                dropTargetGroupId = targeted ? group.id : (dropTargetGroupId == group.id ? nil : dropTargetGroupId)
                if targeted { collapsedSections.remove(key) }
            }

            if !isCollapsed {
                if templates.isEmpty {
                    Text("Drag an existing template card onto the folder above")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Theme.Spacing.md)
                        .padding(.vertical, Theme.Spacing.xs)
                } else {
                    VStack(spacing: Theme.Spacing.xs) {
                        ForEach(templates) { template in
                            TemplatePickerCard(
                                template: template,
                                onEdit: { templateToConfigure = template },
                                onStart: { startTemplate(template) }
                            )
                            .draggable(template.id.uuidString.lowercased()) {
                                dragPreview(template)
                            }
                            .contextMenu {
                                Button { templateToConfigure = template } label: {
                                    Label("Edit Template", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    removeTemplate(template.id, from: group)
                                } label: {
                                    Label("Remove from \(group.name)", systemImage: "folder.badge.minus")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func templateSectionView(config: SectionConfig, templates: [WorkoutTemplate]) -> some View {
        let isCollapsed = collapsedSections.contains(config.type)

        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            // Section header
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isCollapsed { collapsedSections.remove(config.type) }
                    else { collapsedSections.insert(config.type) }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: config.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(config.accent)
                    Text(config.title.uppercased())
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary)
                    Text("(\(templates.count))")
                        .font(Theme.Font.micro)
                        .foregroundStyle(Theme.textSecondary.opacity(0.5))
                    Spacer()
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary.opacity(0.5))
                }
                .padding(.horizontal, Theme.Spacing.xs)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !isCollapsed {
                VStack(spacing: Theme.Spacing.xs) {
                    ForEach(templates) { template in
                        TemplatePickerCard(
                            template: template,
                            onEdit: { templateToConfigure = template },
                            onStart: { startTemplate(template) }
                        )
                        .draggable(template.id.uuidString.lowercased()) {
                            dragPreview(template)
                        }
                        .contextMenu {
                            if !service.templateGroups.isEmpty {
                                Menu("Add to Folder", systemImage: "folder.badge.plus") {
                                    ForEach(service.templateGroups) { folder in
                                        Button(folder.name) {
                                            addTemplate(
                                                template.id,
                                                to: folder,
                                                key: "folder-\(folder.id.uuidString)"
                                            )
                                        }
                                    }
                                }
                            }
                            Button { templateToShare = template } label: {
                                Label("Share Template", systemImage: "square.and.arrow.up")
                            }
                            Button { templateToConfigure = template } label: {
                                Label("Edit Template", systemImage: "pencil")
                            }
                            Button(role: .destructive) {
                                templateToDelete = template
                                showDeleteAlert = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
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

    private func dragPreview(_ template: WorkoutTemplate) -> some View {
        Label(template.name, systemImage: templateIcon(for: template.workout_type))
            .font(Theme.Font.headline)
            .foregroundStyle(Theme.textPrimary)
            .padding(.horizontal, Theme.Spacing.md)
            .padding(.vertical, Theme.Spacing.sm)
            .background(Theme.background, in: Capsule())
    }

    private func templateIcon(for type: String) -> String {
        switch type {
        case "lift": return "dumbbell.fill"
        case "stretch": return "figure.flexibility"
        case "climb": return "figure.climbing"
        case "run": return "figure.run"
        default: return "figure.mixed.cardio"
        }
    }

    // MARK: - Tab: Create

    private var createTabContent: some View {
        templateBuilderCard {
            showCreateTemplateSheet = true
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
            selectedTab = .templates
            collapsedSections = Set(
                service.templateGroups
                    .filter { $0.id != initialTemplateGroupId }
                    .map { "folder-\($0.id.uuidString)" }
            )
            collapsedSections.formUnion(templateSections.map(\.type))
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
        do {
            try await SupabaseService.shared.client
                .from("template_exercises")
                .delete()
                .eq("template_id", value: template.id.uuidString)
                .execute()
            try await SupabaseService.shared.client
                .from("workout_templates")
                .delete()
                .eq("id", value: template.id.uuidString)
                .execute()
            AppLogger.workout.info("[Templates] Deleted template: \(template.name)")
            await service.loadTemplates(userId: userId)
        } catch {
            AppLogger.workout.error("[Templates] DELETE ERROR: \(error)")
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

    // MARK: - Empty Templates

    private var emptyTemplatesState: some View {
        VStack(spacing: Theme.Spacing.xs) {
            Text("No templates yet. Create one with AI or manually.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(Theme.Spacing.lg)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Template Builder Card

    @ViewBuilder
    private func templateBuilderCard(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    Circle()
                        .fill(Theme.accent.opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: "sparkles.rectangle.stack.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text("Create Reusable Workout Templates")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Build with AI or manually, then reuse the routine anytime.")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 6) {
                        Text("AI")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.accent.opacity(0.12), in: Capsule())
                        Text("MANUAL")
                            .font(Theme.Font.micro)
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.textSecondary.opacity(0.12), in: Capsule())
                    }
                    .padding(.top, 2)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Quick Start Card

    @ViewBuilder
    private func quickStartCard(
        icon: String,
        title: String,
        subtitle: String,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    Circle()
                        .fill(color.opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: icon)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(color)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text(subtitle)
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}


// MARK: - TemplatePickerCard
// Tapping the body area → opens edit view.
// Tapping the play button → starts a session.

private struct TemplatePickerCard: View {
    let template: WorkoutTemplate
    let onEdit: () -> Void
    let onStart: () -> Void

    private var accentColor: Color {
        switch template.workout_type {
        case "lift":    return Theme.accentLifting
        case "run":     return Theme.accentRunning
        case "stretch": return Theme.accentStretching
        case "climb":   return Theme.accentClimbing
        default:        return Theme.accent
        }
    }

    private var typeIcon: String {
        switch template.workout_type {
        case "lift":    return "dumbbell.fill"
        case "run":     return "figure.run"
        case "stretch": return "figure.flexibility"
        case "climb":   return "figure.climbing"
        default:        return "figure.mixed.cardio"
        }
    }

    private var subtypeLabel: String? {
        guard let sub = template.workout_subtype else { return nil }
        return sub.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            // ── Body area — tap to EDIT ────────────────────────────────
            Button(action: onEdit) {
                HStack(spacing: Theme.Spacing.md) {
                    ZStack {
                        Circle()
                            .fill(accentColor.opacity(0.18))
                            .frame(width: 44, height: 44)
                        Image(systemName: typeIcon)
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(accentColor)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(template.name)
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)

                        HStack(spacing: 6) {
                            Text(template.workout_type.capitalized)
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)

                            if let sub = subtypeLabel {
                                Text("·")
                                    .font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary)
                                Text(sub)
                                    .font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }

                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // ── Play button — tap to START session ─────────────────────
            Button(action: onStart) {
                ZStack {
                    Circle()
                        .fill(accentColor.opacity(0.18))
                        .frame(width: 48, height: 48)
                    Image(systemName: "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .offset(x: 1) // visual center for play triangle
                }
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(accentColor.opacity(0.05))
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }
}

// MARK: - QuickStartSessionSheet
// Two-path entry for "Log Workout": AI-describe or manually select exercises.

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
    @State private var showAIExercisePicker = false   // add exercise to AI list
    @State private var setCountEditId: UUID? = nil    // which exercise is being edited

    // Manual path
    @State private var showExercisePicker = false
    @State private var selectedExercises: [Exercise] = []

    private var canGenerate: Bool {
        !aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isGenerating
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.sm)

                    if !showAIPath && selectedExercises.isEmpty {
                        // ── Two path buttons ─────────────────────────────
                        VStack(spacing: Theme.Spacing.sm) {
                            aiButton
                            manualButton
                        }
                    } else if showAIPath {
                        aiFlowSection
                    } else {
                        // Manual selected exercises list
                        manualPreviewSection
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Log Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(showAIPath || !selectedExercises.isEmpty ? "Back" : "Cancel") {
                        if showAIPath {
                            withAnimation { showAIPath = false; generatedExercises = []; aiError = nil }
                        } else if !selectedExercises.isEmpty {
                            selectedExercises = []
                        } else {
                            dismiss()
                        }
                    }
                    .tint(Theme.accent)
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(userId: userId) { exercise in
                    if !selectedExercises.contains(where: { $0.id == exercise.id }) {
                        withAnimation { selectedExercises.append(exercise) }
                    }
                }
                .presentationBackground(Color.black)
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
                .presentationBackground(Color.black)
            }
        }
    }

    // MARK: - AI Button

    private var aiButton: some View {
        Button {
            AppLogger.workout.debug("[CreateTemplate] Path: AI")
            withAnimation(.easeInOut(duration: 0.2)) { showAIPath = true }
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.accent.opacity(0.18))
                        .frame(width: 52, height: 52)
                    Image(systemName: "sparkles")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Build with AI")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Describe what you want to do, AI picks the exercises")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .fill(Theme.accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                .stroke(Theme.accent.opacity(0.3), lineWidth: 1)
        )
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - Manual Button

    private var manualButton: some View {
        Button {
            AppLogger.workout.debug("[CreateTemplate] Path: Manual")
            showExercisePicker = true
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.textSecondary.opacity(0.12))
                        .frame(width: 52, height: 52)
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Select Exercises")
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    Text("Pick from your exercise library")
                        .font(Theme.Font.caption)
                        .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(Theme.Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
    }

    // MARK: - AI Flow

    @ViewBuilder
    private var aiFlowSection: some View {
        VStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("DESCRIBE TODAY'S WORKOUT")
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, Theme.Spacing.xs)

                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    TextEditor(text: $aiPrompt)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textPrimary)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 90)
                        .padding(.horizontal, Theme.Spacing.xs)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.sm, style: .continuous)
                                .fill(Color.white.opacity(0.04))
                        )
                        .overlay(alignment: .topLeading) {
                            if aiPrompt.isEmpty {
                                Text("e.g. Heavy chest and tricep day")
                                    .font(Theme.Font.callout)
                                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
                                    .padding(.horizontal, Theme.Spacing.sm)
                                    .padding(.top, 10)
                                    .allowsHitTesting(false)
                            }
                        }

                    if let err = aiError {
                        Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                    }

                    if generatedExercises.isEmpty {
                        Button {
                            Task { await generateExercises() }
                        } label: {
                            HStack(spacing: Theme.Spacing.xs) {
                                if isGenerating {
                                    ProgressView().tint(Theme.textPrimary).scaleEffect(0.9)
                                    Text("Generating…").font(Theme.Font.headline)
                                } else {
                                    Image(systemName: "sparkles").font(.system(size: 14, weight: .semibold))
                                    Text("Generate").font(Theme.Font.headline)
                                }
                            }
                            .foregroundStyle(Theme.textPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Theme.Spacing.sm)
                        }
                        .buttonStyle(.glassProminent)
                        .tint(Theme.accent)
                        .disabled(!canGenerate)
                    }
                }
                .padding(Theme.Spacing.md)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            }

            if !generatedExercises.isEmpty {
                aiPreviewSection
            }
        }
    }

    private var aiPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("EXERCISES (\(generatedExercises.count))")
                    .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { generatedExercises = []; aiError = nil } label: {
                    Text("Regenerate").font(Theme.Font.micro).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Spacing.xs)

            VStack(spacing: 6) {
                ForEach($generatedExercises) { $ex in
                    aiExerciseRow(ex: $ex)
                }
            }

            // Add Exercise button
            Button { showAIExercisePicker = true } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Add Exercise")
                        .font(Theme.Font.callout)
                }
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glass)
            .tint(Theme.accent)

            Button {
                Task { await startAISession() }
            } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    if isStarting {
                        ProgressView().tint(Theme.textPrimary).scaleEffect(0.9)
                        Text("Starting…").font(Theme.Font.headline)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                        Text("Start Session").font(Theme.Font.headline)
                    }
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accentLifting)
            .disabled(generatedExercises.isEmpty || isStarting)
        }
    }

    @ViewBuilder
    private func aiExerciseRow(ex: Binding<ParsedExercise>) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            // Exercise name + muscle group
            VStack(alignment: .leading, spacing: 3) {
                Text(ex.wrappedValue.name)
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(ex.wrappedValue.muscleGroup.capitalized)
                    .font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Tappable set count — opens stepper alert
            Button {
                setCountEditId = ex.wrappedValue.id
            } label: {
                Text("\(ex.wrappedValue.sets.count) sets")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)

            // Trash — delete
            Button {
                withAnimation { generatedExercises.removeAll { $0.id == ex.wrappedValue.id } }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "FF3B30").opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        .alert("Sets for \(ex.wrappedValue.name)",
               isPresented: Binding(
                   get: { setCountEditId == ex.wrappedValue.id },
                   set: { if !$0 { setCountEditId = nil } }
               )
        ) {
            Stepper("\(ex.wrappedValue.sets.count) sets",
                    value: Binding(
                        get: { ex.wrappedValue.sets.count },
                        set: { newCount in
                            let current = ex.wrappedValue.sets.count
                            if newCount > current {
                                for i in current..<newCount {
                                    ex.sets.wrappedValue.append(ParsedSet(setNumber: i + 1, weightKg: nil, weightLb: nil, reps: nil, isBodyweight: false))
                                }
                            } else if newCount < current && newCount >= 1 {
                                ex.sets.wrappedValue = Array(ex.sets.wrappedValue.prefix(newCount))
                            }
                        }
                    ),
                    in: 1...10)
            Button("Done") { setCountEditId = nil }
        }
    }

    // MARK: - Manual Preview

    private var manualPreviewSection: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text("SELECTED (\(selectedExercises.count))")
                    .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                Spacer()
                Button { showExercisePicker = true } label: {
                    Label("Add More", systemImage: "plus")
                        .font(Theme.Font.micro).foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Theme.Spacing.xs)

            VStack(spacing: 6) {
                ForEach(selectedExercises) { ex in
                    HStack(spacing: Theme.Spacing.sm) {
                        Text(ex.name).font(Theme.Font.headline).foregroundStyle(Theme.textPrimary)
                        Spacer()
                        Button {
                            withAnimation { selectedExercises.removeAll { $0.id == ex.id } }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Theme.textSecondary.opacity(0.5))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, Theme.Spacing.md)
                    .padding(.vertical, Theme.Spacing.sm)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
                }
            }

            Button {
                Task { await startManualSession() }
            } label: {
                HStack(spacing: Theme.Spacing.xs) {
                    Image(systemName: "play.fill").font(.system(size: 14, weight: .semibold))
                    Text("Start Session").font(Theme.Font.headline)
                }
                .foregroundStyle(Theme.textPrimary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.sm)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.accentLifting)
            .disabled(selectedExercises.isEmpty)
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
            aiError = "Could not generate exercises. Try adding more detail."
            return
        }
        withAnimation(.easeOut(duration: 0.3)) { generatedExercises = parsed.exercises }
    }

    private func startAISession() async {
        guard !generatedExercises.isEmpty else { return }
        isStarting = true
        defer { isStarting = false }

        let logger = WorkoutLoggerService(name: "Custom Workout", workoutType: "lift")
        for ex in generatedExercises {
            // Resolve or create exercise in DB
            let service = ExerciseService.shared
            if service.exercises.isEmpty { await service.loadExercises(userId: userId) }
            let key = ex.name.lowercased().trimmingCharacters(in: .whitespaces)
            let resolved = service.exercises.first { $0.name.lowercased().trimmingCharacters(in: .whitespaces) == key }
            if let exercise = resolved {
                await logger.addExercise(exercise, userId: userId)
            }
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
