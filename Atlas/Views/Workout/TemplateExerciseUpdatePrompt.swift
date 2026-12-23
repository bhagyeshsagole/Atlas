import SwiftUI

struct TemplateExerciseUpdatePromptModifier: ViewModifier {
    @Bindable var logger: WorkoutLoggerService
    let userId: UUID

    @State private var isUpdating = false
    @State private var updateError: String? = nil

    func body(content: Content) -> some View {
        content
            .overlay {
                if let exercise = logger.pendingTemplateExercise {
                    ZStack {
                        Color.black.opacity(0.48)
                            .ignoresSafeArea()

                        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
                            Label("UPDATE TEMPLATE?", systemImage: "rectangle.stack.badge.plus")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)

                            Text("You added \(exercise.name) to this workout. Add it to ‘\(logger.sessionName)’ too?")
                                .font(Theme.Font.title2)
                                .foregroundStyle(Theme.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)

                            if let updateError {
                                Text(updateError)
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.readinessRed)
                            }

                            HStack(spacing: Theme.Spacing.sm) {
                                Button("No") {
                                    updateError = nil
                                    logger.keepAddedExerciseSessionOnly(exercise)
                                }
                                .buttonStyle(.glass)
                                .frame(maxWidth: .infinity)
                                .disabled(isUpdating)

                                Button {
                                    isUpdating = true
                                    updateError = nil
                                    Task {
                                        let saved = await logger.applyAddedExerciseToTemplate(
                                            exercise,
                                            userId: userId
                                        )
                                        isUpdating = false
                                        if !saved {
                                            updateError = "Couldn't update the template. Check your connection and try Yes again."
                                        }
                                    }
                                } label: {
                                    if isUpdating {
                                        ProgressView()
                                            .tint(Theme.background)
                                    } else {
                                        Text("Yes")
                                    }
                                }
                                .buttonStyle(.glassProminent)
                                .tint(Theme.accent)
                                .foregroundStyle(Theme.background)
                                .frame(maxWidth: .infinity)
                                .disabled(isUpdating)
                            }
                        }
                        .padding(Theme.Spacing.lg)
                        .frame(maxWidth: 520, alignment: .leading)
                        .glassEffect(
                            .regular,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                        )
                        .padding(Theme.Spacing.md)
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                    }
                    .zIndex(100)
                }
            }
            .animation(.spring(duration: 0.24), value: logger.pendingTemplateExercise?.id)
            .onChange(of: logger.pendingTemplateExercise?.id) { _, _ in
                updateError = nil
                isUpdating = false
            }
    }
}

extension View {
    func templateExerciseUpdatePrompt(
        logger: WorkoutLoggerService,
        userId: UUID
    ) -> some View {
        modifier(TemplateExerciseUpdatePromptModifier(logger: logger, userId: userId))
    }
}
