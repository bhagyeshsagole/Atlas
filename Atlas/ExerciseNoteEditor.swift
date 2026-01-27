import SwiftUI

struct ExerciseNoteEditor: View {
    let exerciseName: String
    let initialText: String
    let onSave: (String) -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @FocusState private var isFocused: Bool
    @State private var didCommit = false

    init(
        exerciseName: String,
        initialText: String,
        onSave: @escaping (String) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.exerciseName = exerciseName
        self.initialText = initialText
        self.onSave = onSave
        self.onDelete = onDelete
        _text = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("Notes for \(exerciseName)")
                    .appFont(.headline, weight: .semibold)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, AppStyle.contentPaddingLarge)

                GlassCard {
                    TextEditor(text: $text)
                        .focused($isFocused)
                        .appFont(.body, weight: .regular)
                        .frame(minHeight: 180, alignment: .topLeading)
                        .scrollContentBackground(.hidden)
                        .padding(4)
                }
                .padding(.horizontal, AppStyle.contentPaddingLarge)

                Spacer()
            }
            .padding(.top, AppStyle.contentPaddingLarge)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        commit()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .navigationTitle("Edit Note")
            .navigationBarTitleDisplayMode(.inline)
            .atlasBackground()
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                isFocused = true
            }
        }
        .onDisappear {
            commit(andDismiss: false)
        }
    }

    private func commit(andDismiss: Bool = true) {
        guard didCommit == false else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            onDelete()
        } else {
            onSave(trimmed)
        }
        didCommit = true
        if andDismiss {
            dismiss()
        }
    }
}

