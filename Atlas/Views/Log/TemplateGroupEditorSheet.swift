import SwiftUI

struct TemplateGroupEditorSheet: View {
    let group: TemplateGroup
    let userId: UUID

    @Environment(\.dismiss) private var dismiss
    private var service: ExerciseService { .shared }

    var body: some View {
        NavigationStack {
            List {
                Section("Templates in \(group.name)") {
                    ForEach(service.templates) { template in
                        let included = service.templateGroupItems.contains {
                            $0.group_id == group.id && $0.template_id == template.id
                        }
                        Button {
                            Task { await service.setTemplate(template.id, in: group.id, included: !included) }
                        } label: {
                            HStack {
                                Image(systemName: WidgetLikeMeta.icon(for: template.workout_type))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(template.name).foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Image(systemName: included ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(included ? Theme.textPrimary : Theme.textSecondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .atlasBackground()
            .navigationTitle("Manage Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .task {
                if service.templates.isEmpty { await service.loadTemplates(userId: userId) }
            }
        }
    }
}

private enum WidgetLikeMeta {
    static func icon(for type: String) -> String {
        switch type {
        case "lift": "dumbbell.fill"
        case "stretch": "figure.flexibility"
        case "climb": "figure.climbing"
        case "run": "figure.run"
        default: "figure.mixed.cardio"
        }
    }
}
