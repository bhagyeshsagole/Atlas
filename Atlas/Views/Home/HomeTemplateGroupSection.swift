import SwiftUI

/// One pinned group of workouts on Today.
struct HomeTemplateGroupSection: View {
    let group: TemplateGroup
    let templates: [WorkoutTemplate]
    let onChange: () -> Void
    let onRemove: () -> Void
    let onStart: (WorkoutTemplate) -> Void
    let onEdit: (WorkoutTemplate) -> Void

    var body: some View {
        AtlasSection(group.name) {
            if templates.isEmpty {
                Button(action: onChange) { AtlasRow("Choose workouts for this group", opens: true) }.buttonStyle(PressStyle())
            } else {
                VStack(spacing: 0) {
                    ForEach(templates) { template in
                        HStack(spacing: 0) {
                            Button { onStart(template) } label: { AtlasRow(template.name, detail: "Start") { PartBadge(role: .training, symbol: WorkoutLook.symbol(template.workout_type)) } }
                                .buttonStyle(PressStyle()).accessibilityLabel("Start \(template.name)")
                            Button("Edit \(template.name)", systemImage: "pencil") { onEdit(template) }.labelStyle(TapIcon()).buttonStyle(PressStyle())
                        }
                    }
                }
            }
        } more: {
            OptionsMenu("Options for \(group.name)") {
                Button("Change group", systemImage: "arrow.triangle.2.circlepath", action: onChange)
                Button("Remove from Today", systemImage: "minus.circle", role: .destructive, action: onRemove)
            }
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
            AtlasPage {
                if displayedGroups.isEmpty {
                    EmptyPicture(picture: .weeks(Array(repeating: 0, count: 6), palette: Look.shared.palette), sentence: "Put workouts that belong together in a group, such as upper and lower body.", action: "Create a group") { create() }
                } else {
                    VStack(spacing: 0) {
                        ForEach(displayedGroups) { group in
                            let isOn = selectedGroupIds.contains(group.id.atlasId)
                            Button { toggle(group) } label: {
                                AtlasRow(group.name, detail: TrendWords.count(previewTemplateCounts[group.id] ?? service.templates(in: group).count, "workout", "workouts"), value: isOn ? "On Today" : nil) {
                                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3).accessibilityHidden(true)
                                }
                            }
                            .buttonStyle(PressStyle()).accessibilityAddTraits(isOn ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle("Groups on Today").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { Button("New group", systemImage: "folder.badge.plus") { create() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                guard !previewMode else { return }
                await service.loadTemplates(userId: userId)
            }
            .alert("New group", isPresented: $showCreateGroup) {
                TextField("Upper and lower", text: $newGroupName)
                Button("Create") {
                    let name = newGroupName.trimmed
                    guard !name.isEmpty else { return }
                    Task {
                        if let group = await service.createTemplateGroup(name: name, userId: userId) {
                            if !selectedGroupIds.contains(group.id.atlasId) { selectedGroupIds.append(group.id.atlasId) }
                            groupToEdit = group
                        }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("You choose its workouts next.") }
            .sheet(item: $groupToEdit) { TemplateGroupEditorSheet(group: $0, userId: userId) }
        }
        .tint(AtlasDesign.Ink.primary)
    }

    private func create() { (newGroupName, showCreateGroup) = ("", true) }

    private func toggle(_ group: TemplateGroup) {
        let id = group.id.atlasId
        if selectedGroupIds.contains(id) {
            selectedGroupIds.removeAll { $0 == id }
        } else {
            selectedGroupIds.append(id)
        }
    }
}
