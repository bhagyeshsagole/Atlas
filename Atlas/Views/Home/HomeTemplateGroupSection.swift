import SwiftUI

struct HomeTemplateGroupSection: View {
    let group: TemplateGroup
    let templates: [WorkoutTemplate]
    let onChange: () -> Void
    let onRemove: () -> Void
    let onStart: (WorkoutTemplate) -> Void
    let onEdit: (WorkoutTemplate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "folder.fill")
                    .foregroundStyle(Theme.textPrimary)
                Text(group.name)
                    .font(Theme.Font.title2)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Menu {
                    Button("Change Group", systemImage: "arrow.triangle.2.circlepath", action: onChange)
                    Button("Remove Section", systemImage: "minus.circle", role: .destructive, action: onRemove)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            if templates.isEmpty {
                Button("Choose templates for this group", action: onChange)
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.vertical, Theme.Spacing.md)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(templates) { template in
                            ZStack(alignment: .topTrailing) {
                                Button { onStart(template) } label: {
                                    templateCard(template)
                                }
                                .buttonStyle(.plain)

                                Button { onEdit(template) } label: {
                                    Image(systemName: "pencil")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                        .frame(width: 32, height: 32)
                                        .background(.ultraThinMaterial, in: Circle())
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Edit \(template.name)")
                                .padding(8)
                            }
                        }
                    }
                }
            }
        }
    }

    private func templateCard(_ template: WorkoutTemplate) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon(for: template.workout_type))
                .font(.system(size: 20, weight: .semibold))
            Spacer()
            Text(template.name)
                .font(Theme.Font.headline)
                .lineLimit(2)
            Label("Start", systemImage: "play.fill")
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(14)
        .frame(width: 174, height: 136, alignment: .leading)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private func icon(for type: String) -> String {
        switch type {
        case "lift": "dumbbell.fill"
        case "stretch": "figure.flexibility"
        case "climb": "figure.climbing"
        case "run": "figure.run"
        default: "figure.mixed.cardio"
        }
    }
}

struct HomeTemplateGroupPickerSheet: View {
    let userId: UUID
    @Binding var selectedGroupIds: [String]
    private let previewGroups: [TemplateGroup]?
    private let previewTemplateCounts: [UUID: Int]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasPreviewMode) private var previewMode
    private var service: ExerciseService { .shared }
    @State private var showCreateGroup = false
    @State private var newGroupName = ""
    @State private var groupToEdit: TemplateGroup? = nil

    init(
        userId: UUID,
        selectedGroupIds: Binding<[String]>,
        previewGroups: [TemplateGroup]? = nil,
        previewTemplateCounts: [UUID: Int] = [:]
    ) {
        self.userId = userId
        _selectedGroupIds = selectedGroupIds
        self.previewGroups = previewGroups
        self.previewTemplateCounts = previewTemplateCounts
    }

    private var displayedGroups: [TemplateGroup] {
        previewGroups ?? service.templateGroups
    }

    var body: some View {
        NavigationStack {
            List(displayedGroups) { group in
                Button {
                    toggle(group)
                } label: {
                    HStack {
                        Image(systemName: "folder.fill")
                        VStack(alignment: .leading) {
                            Text(group.name)
                            Text("\(previewTemplateCounts[group.id] ?? service.templates(in: group).count) templates")
                                .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        if selectedGroupIds.contains(group.id.uuidString.lowercased()) {
                            Image(systemName: "checkmark.circle.fill")
                        }
                    }
                    .foregroundStyle(Theme.textPrimary)
                }
            }
            .scrollContentBackground(.hidden)
            .atlasBackground()
            .navigationTitle("Workout Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { newGroupName = ""; showCreateGroup = true } label: {
                        Image(systemName: "folder.badge.plus")
                    }
                }
            }
            .overlay {
                if displayedGroups.isEmpty {
                    ContentUnavailableView {
                        Label("No Groups", systemImage: "folder.badge.plus")
                    } description: {
                        Text("Create a workout group, then add your templates.")
                    } actions: {
                        Button("Create Workout Group") {
                            newGroupName = ""
                            showCreateGroup = true
                        }
                        .buttonStyle(.glassProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                    }
                }
            }
            .task {
                guard !previewMode else { return }
                await service.loadTemplates(userId: userId)
            }
            .alert("New Workout Group", isPresented: $showCreateGroup) {
                TextField("e.g. Upper / Lower", text: $newGroupName)
                Button("Create") {
                    let name = newGroupName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !name.isEmpty else { return }
                    Task {
                        if let group = await service.createTemplateGroup(name: name, userId: userId) {
                            let id = group.id.uuidString.lowercased()
                            if !selectedGroupIds.contains(id) { selectedGroupIds.append(id) }
                            groupToEdit = group
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can choose the templates immediately after creating it.")
            }
            .sheet(item: $groupToEdit) { group in
                TemplateGroupEditorSheet(group: group, userId: userId)
                    .presentationBackground(Theme.background)
            }
        }
    }

    private func toggle(_ group: TemplateGroup) {
        let id = group.id.uuidString.lowercased()
        if selectedGroupIds.contains(id) {
            selectedGroupIds.removeAll { $0 == id }
        } else {
            selectedGroupIds.append(id)
        }
    }
}
