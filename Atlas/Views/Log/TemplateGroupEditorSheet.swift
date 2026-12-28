import SwiftUI

/// Which workouts belong to a group.
struct TemplateGroupEditorSheet: View {
    let group: TemplateGroup
    let userId: UUID
    private var service: ExerciseService { .shared }

    var body: some View {
        AtlasSheet(group.name) {
            if service.templates.isEmpty { Text("Create a workout first, then add it here.").foregroundStyle(AtlasDesign.Ink.secondary) }
            VStack(spacing: 0) {
                ForEach(service.templates) { template in
                    let isIn = service.templateGroupItems.contains { $0.group_id == group.id && $0.template_id == template.id }
                    Button { Task { await service.setTemplate(template.id, in: group.id, included: !isIn) } } label: {
                        AtlasRow(template.name, detail: template.workout_type.athleteTitle) { Image(systemName: isIn ? "checkmark.circle.fill" : "circle").font(.title3).accessibilityHidden(true) }
                    }
                    .buttonStyle(PressStyle()).accessibilityAddTraits(isIn ? .isSelected : [])
                }
            }
        }
        .task { if service.templates.isEmpty { await service.loadTemplates(userId: userId) } }
    }
}
