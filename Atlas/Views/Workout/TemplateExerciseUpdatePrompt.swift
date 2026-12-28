import SwiftUI

/// Asks once whether an exercise that was added during a session belongs in its template too.
/// It lies over the page, because another sheet can be open at that moment.
struct TemplateExerciseUpdatePromptModifier: ViewModifier {
    @Bindable var logger: WorkoutLoggerService
    let userId: UUID
    @State private var isUpdating = false
    @State private var updateError: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let exercise = logger.pendingTemplateExercise {
                    ZStack(alignment: .bottom) {
                        Color.white.opacity(0.35).ignoresSafeArea()
                        AtlasPanel(floats: true) {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("Add \(exercise.name) to the template too?").font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                                Text("You started from \(logger.sessionName). This workout has the exercise either way.").foregroundStyle(AtlasDesign.Ink.secondary)
                                if let updateError { Text(updateError).font(.subheadline).foregroundStyle(AtlasDesign.Ink.warning) }
                                HStack(spacing: 12) {
                                    Button("This time only") {
                                        updateError = nil
                                        logger.keepAddedExerciseSessionOnly(exercise)
                                    }
                                    .buttonStyle(AtlasActionStyle(emphasis: .secondary))
                                    Button(isUpdating ? "Adding" : "Add to template") { add(exercise) }.buttonStyle(AtlasActionStyle(emphasis: .primary, showsProgress: isUpdating))
                                }
                                .disabled(isUpdating)
                            }
                        }
                        .frame(maxWidth: 520).padding(8)
                    }
                    .transition(.opacity)
                    .accessibilityAddTraits(.isModal)
                    .zIndex(100)
                }
            }
            .animation(.smooth(duration: 0.24), value: logger.pendingTemplateExercise?.id)
            .onChange(of: logger.pendingTemplateExercise?.id) { _, _ in
                updateError = nil
                isUpdating = false
            }
    }

    private func add(_ exercise: Exercise) {
        isUpdating = true
        updateError = nil
        Task {
            let saved = await logger.applyAddedExerciseToTemplate(exercise, userId: userId)
            isUpdating = false
            if !saved { updateError = "Couldn’t update the template. Check your connection and try again." }
        }
    }
}

extension View {
    func templateExerciseUpdatePrompt(logger: WorkoutLoggerService, userId: UUID) -> some View {
        modifier(TemplateExerciseUpdatePromptModifier(logger: logger, userId: userId))
    }
}
