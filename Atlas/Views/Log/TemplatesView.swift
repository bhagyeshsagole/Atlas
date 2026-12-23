import SwiftUI

// MARK: - TemplatesView

struct TemplatesView: View {
    let userId: UUID

    @State private var navigateToTemplate: WorkoutTemplate? = nil
    @State private var showCreateSheet: Bool = false
    @State private var templateToDelete: WorkoutTemplate? = nil
    @State private var templateToShare: WorkoutTemplate? = nil
    @State private var collapsed: Set<String> = []
    @State private var showCreateGroup = false
    @State private var newGroupName = ""
    @State private var groupToEdit: TemplateGroup? = nil
    @State private var dropTargetGroupId: UUID? = nil
    @State private var groupErrorMessage: String? = nil

    private var service: ExerciseService { ExerciseService.shared }

    // Group order and display config
    private struct SectionConfig {
        let type: String
        let title: String
        let icon: String
        let accent: Color
    }
    private let sections: [SectionConfig] = [
        SectionConfig(type: "lift",    title: "Weight Training", icon: "dumbbell.fill",       accent: Theme.accentLifting),
        SectionConfig(type: "stretch", title: "Stretching",      icon: "figure.flexibility",  accent: Theme.accentStretching),
        SectionConfig(type: "climb",   title: "Rock Climbing",   icon: "figure.climbing",     accent: Theme.accentClimbing),
    ]

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.sm)

                    if service.isLoading {
                        ProgressView()
                            .tint(Theme.accent)
                            .padding(.top, Theme.Spacing.xl)
                    } else if service.templates.isEmpty {
                        emptyState
                    } else {
                        ForEach(service.templateGroups) { group in
                            customGroupSection(group)
                        }

                        ForEach(sections, id: \.type) { sec in
                            let group = service.templates.filter { $0.workout_type == sec.type }
                            if !group.isEmpty {
                                templateSection(config: sec, templates: group)
                            }
                        }

                        // Catch-all for any unrecognised types
                        let knownTypes = Set(sections.map(\.type))
                        let others = service.templates.filter { !knownTypes.contains($0.workout_type) }
                        if !others.isEmpty {
                            templateSection(
                                config: SectionConfig(type: "other", title: "Other",
                                                      icon: "figure.mixed.cardio", accent: Theme.textSecondary),
                                templates: others
                            )
                        }
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Templates")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button { showCreateSheet = true } label: {
                            Label("New Template", systemImage: "plus.rectangle")
                        }
                        Button { newGroupName = ""; showCreateGroup = true } label: {
                            Label("New Group", systemImage: "folder.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .tint(Theme.accent)
                }
            }
            .navigationDestination(item: $navigateToTemplate) { template in
                TemplateDetailView(templateId: template.id, userId: userId)
            }
            .sheet(isPresented: $showCreateSheet) {
                CreateTemplateView(userId: userId) { template in
                    navigateToTemplate = template
                }
                .presentationBackground(Theme.background)
            }
            .sheet(item: $templateToShare) { t in
                ShareTemplateSheet(templateId: t.id.uuidString.lowercased(), templateName: t.name)
                    .presentationBackground(Theme.background)
            }
            .sheet(item: $groupToEdit) { group in
                TemplateGroupEditorSheet(group: group, userId: userId)
                    .presentationBackground(Theme.background)
            }
            .task { await service.loadTemplates(userId: userId) }
            .alert("New Template Group", isPresented: $showCreateGroup) {
                TextField("e.g. Upper / Lower", text: $newGroupName)
                Button("Create") {
                    let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    Task {
                        if let group = await service.createTemplateGroup(name: name, userId: userId) {
                            collapsed.remove("group-\(group.id.uuidString)")
                        } else {
                            groupErrorMessage = service.templateGroupError
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This creates an empty folder. Touch and hold any template card, then drag it onto the folder.")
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
            .alert(
                "Delete \"\(templateToDelete?.name ?? "")\"?",
                isPresented: Binding(
                    get: { templateToDelete != nil },
                    set: { if !$0 { templateToDelete = nil } }
                )
            ) {
                Button("Delete", role: .destructive) {
                    guard let t = templateToDelete else { return }
                    templateToDelete = nil
                    Task { await service.deleteTemplate(templateId: t.id) }
                }
                Button("Cancel", role: .cancel) { templateToDelete = nil }
            } message: {
                Text("This will permanently delete the template and all its exercises.")
            }
        }
    }

    // MARK: - Section

    @ViewBuilder
    private func customGroupSection(_ group: TemplateGroup) -> some View {
        let templates = service.templates(in: group)
        let key = "group-\(group.id.uuidString)"
        let isCollapsed = collapsed.contains(key)
        let isDropTarget = dropTargetGroupId == group.id
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.md) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if isCollapsed { collapsed.remove(key) }
                        else { collapsed.insert(key) }
                    }
                } label: {
                    HStack(spacing: Theme.Spacing.md) {
                        Image(systemName: isDropTarget ? "folder.fill.badge.plus" : "folder.fill")
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .symbolEffect(.bounce, value: isDropTarget)
                        VStack(alignment: .leading, spacing: 3) {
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
                    Button { groupToEdit = group } label: { Label("Manage Templates", systemImage: "checklist") }
                    Button(role: .destructive) {
                        Task { await service.deleteTemplateGroup(id: group.id) }
                    } label: { Label("Delete Group", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").foregroundStyle(Theme.textSecondary)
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
                if targeted { collapsed.remove(key) }
            }

            if !isCollapsed {
                if templates.isEmpty {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down")
                        Text("Touch and hold a template below, then drag it onto this folder")
                    }
                    .font(Theme.Font.caption)
                    .foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.md)
                } else {
                    ForEach(templates) { template in
                        TemplateCard(template: template, exerciseCount: 0, onStart: {}, onTap: { navigateToTemplate = template })
                            .draggable(template.id.uuidString.lowercased()) {
                                dragPreview(template)
                            }
                            .contextMenu {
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

    @ViewBuilder
    private func templateSection(config: SectionConfig, templates: [WorkoutTemplate]) -> some View {
        let isCollapsed = collapsed.contains(config.type)

        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            // Tappable section header
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isCollapsed { collapsed.remove(config.type) }
                    else { collapsed.insert(config.type) }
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
                LazyVStack(spacing: Theme.Spacing.sm) {
                    ForEach(templates) { template in
                        TemplateCard(
                            template: template,
                            exerciseCount: 0,
                            onStart: { },
                            onTap: { navigateToTemplate = template }
                        )
                        .draggable(template.id.uuidString.lowercased()) {
                            dragPreview(template)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                templateToDelete = template
                            } label: { Label("Delete", systemImage: "trash") }
                        }
                        .swipeActions(edge: .leading, allowsFullSwipe: false) {
                            Button { templateToShare = template } label: {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }
                            .tint(Theme.accent)
                        }
                        .contextMenu {
                            if !service.templateGroups.isEmpty {
                                Menu("Add to Folder", systemImage: "folder.badge.plus") {
                                    ForEach(service.templateGroups) { folder in
                                        Button(folder.name) {
                                            addTemplate(
                                                template.id,
                                                to: folder,
                                                key: "group-\(folder.id.uuidString)"
                                            )
                                        }
                                    }
                                }
                            }
                            Button { templateToShare = template } label: {
                                Label("Share with Friend", systemImage: "square.and.arrow.up")
                            }
                            Button(role: .destructive) {
                                templateToDelete = template
                            } label: {
                                Label("Delete \(template.name)", systemImage: "trash")
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func addTemplate(_ templateId: UUID, to group: TemplateGroup, key: String) {
        collapsed.remove(key)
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

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Text("No templates yet. Tap + to create your first workout template.")
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, Theme.Spacing.lg)
                .padding(.vertical, Theme.Spacing.xl)
        }
        .frame(maxWidth: .infinity)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .padding(.top, Theme.Spacing.xl)
    }
}
