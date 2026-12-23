import SwiftUI
import Supabase

struct TemplateShareReviewSheet: View {

    let share: SocialShare
    @State var payload: TemplateSharePayload
    let userId: String

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saved = false
    @State private var error: String? = nil
    @State private var showExercisePicker = false

    private var userUUID: UUID? { UUID(uuidString: userId) }

    var body: some View {
        NavigationStack {
            ZStack { Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: Theme.Spacing.lg) {
                        senderBanner

                        VStack(alignment: .leading, spacing: 4) {
                            TextField("Template name", text: $payload.name)
                                .font(Theme.Font.rounded(22, weight: .bold))
                                .foregroundStyle(Theme.textPrimary)
                            Text("Tap to rename · edit sets below")
                                .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                        }

                        Text("Review and edit the exercises, then accept to add this template to your library.")
                            .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)

                        Button {
                            showExercisePicker = true
                        } label: {
                            Label("Add Exercise", systemImage: "plus.circle.fill")
                                .font(Theme.Font.callout)
                                .foregroundStyle(Theme.accent)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(Theme.Spacing.sm)
                                .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
                        }
                        .buttonStyle(.plain)

                        if payload.exercises.isEmpty {
                            Text("Add at least one exercise to save this template.")
                                .font(Theme.Font.micro)
                                .foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        ForEach(Array(payload.exercises.indices), id: \.self) { idx in
                            exerciseRow(index: idx, ex: $payload.exercises[idx])
                        }

                        if let err = error {
                            Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                        }

                        HStack(spacing: Theme.Spacing.sm) {
                            Button {
                                Task { try? await SocialService.shared
                                    .respondToShare(shareId: share.id, accept: false, userId: userId)
                                    dismiss()
                                }
                            } label: {
                                Text("Decline").font(Theme.Font.rounded(16, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(maxWidth: .infinity).frame(height: 50)
                                    .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            }
                            .buttonStyle(.plain)

                            Button { Task { await accept() } } label: {
                                Group {
                                    if isSaving { ProgressView().tint(.black) }
                                    else if saved { Label("Saved!", systemImage: "checkmark").font(Theme.Font.rounded(16, weight: .bold)) }
                                    else { Text("Add to Library").font(Theme.Font.rounded(16, weight: .bold)) }
                                }
                            }
                            .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 50)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            .disabled(isSaving || saved || payload.exercises.isEmpty)
                        }
                    }
                    .padding(Theme.Spacing.md)
                }
            }
            .navigationTitle("Review Template")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                if let uid = userUUID {
                    ExercisePicker(userId: uid) { exercise in
                        addExercise(exercise)
                    }
                    .presentationBackground(Theme.background)
                } else {
                    VStack(spacing: Theme.Spacing.md) {
                        Text("Could not open exercise picker.")
                            .font(Theme.Font.callout)
                            .foregroundStyle(Theme.textSecondary)
                        Button("Close") { showExercisePicker = false }
                            .foregroundStyle(Theme.accent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                }
            }
        }
    }

    private var senderBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "list.clipboard.fill").foregroundStyle(Theme.accent)
            Text("Shared by \(share.sender?.displayTitle ?? "a friend")")
                .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            if let msg = share.message {
                Text("· \"\(msg)\"").font(Theme.Font.micro).foregroundStyle(Theme.accent).lineLimit(1)
            }
        }
        .padding(Theme.Spacing.sm)
        .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
    }

    private func exerciseRow(index: Int, ex: Binding<TemplateSharePayload.ShareTemplateExercise>) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: 3) {
                Text(ex.wrappedValue.exercise_name)
                    .font(Theme.Font.callout).fontWeight(.semibold).foregroundStyle(Theme.textPrimary)
                if let mg = ex.wrappedValue.muscle_group {
                    Text(mg.capitalized).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                }
            }
            Spacer()
            // Sets stepper
            HStack(spacing: 8) {
                Button {
                    if ex.wrappedValue.default_sets > 1 { ex.default_sets.wrappedValue -= 1 }
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)

                Text("\(ex.wrappedValue.default_sets) sets")
                    .font(Theme.Font.caption).fontWeight(.semibold).foregroundStyle(Theme.textPrimary)
                    .frame(width: 56)

                Button { ex.default_sets.wrappedValue += 1 } label: {
                    Image(systemName: "plus.circle.fill").foregroundStyle(Theme.accent)
                }
                .buttonStyle(.plain)
            }

            Button {
                payload.exercises.remove(at: index)
            } label: {
                Image(systemName: "trash")
                    .foregroundStyle(Theme.readinessRed)
            }
            .buttonStyle(.plain)
        }
        .padding(Theme.Spacing.md)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
    }

    private func addExercise(_ exercise: Exercise) {
        let alreadyExists = payload.exercises.contains {
            $0.exercise_name.trimmingCharacters(in: .whitespacesAndNewlines).localizedCaseInsensitiveCompare(
                exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
            ) == .orderedSame
        }
        guard !alreadyExists else { return }

        payload.exercises.append(
            TemplateSharePayload.ShareTemplateExercise(
                exercise_name: exercise.name,
                muscle_group: exercise.muscle_group,
                category: exercise.category,
                default_sets: 3
            )
        )
    }

    private func accept() async {
        isSaving = true
        let db = SupabaseService.shared.client
        do {
            struct TInsert: Encodable {
                let user_id: String; let name: String; let workout_type: String
            }
            struct TResult: Decodable { let id: String }
            let result: TResult = try await db.from("workout_templates")
                .insert(TInsert(user_id: userId, name: payload.name, workout_type: payload.workout_type))
                .select("id").single().execute().value

            for (i, ex) in payload.exercises.enumerated() {
                struct ExRow: Decodable { let id: String }
                let existing: [ExRow] = (try? await db.from("exercises")
                    .select("id").ilike("name", pattern: ex.exercise_name).limit(1)
                    .execute().value) ?? []

                let exId: String
                if let found = existing.first {
                    exId = found.id
                } else {
                    struct ExInsert: Encodable {
                        let name: String; let muscle_group: String?
                        let category: String; let is_default: Bool; let created_by: String
                    }
                    let newEx: ExRow = try await db.from("exercises")
                        .insert(ExInsert(name: ex.exercise_name, muscle_group: ex.muscle_group,
                                         category: ex.category ?? "compound",
                                         is_default: false, created_by: userId))
                        .select("id").single().execute().value
                    exId = newEx.id
                }

                struct TExInsert: Encodable {
                    let template_id: String; let exercise_id: String
                    let display_order: Int; let default_sets: Int
                }
                try await db.from("template_exercises")
                    .insert(TExInsert(template_id: result.id, exercise_id: exId,
                                      display_order: i, default_sets: ex.default_sets))
                    .execute()
            }

            try await SocialService.shared.respondToShare(shareId: share.id, accept: true, userId: userId)
            saved = true
            try? await Task.sleep(for: .seconds(1.2))
            dismiss()
        } catch {
            self.error = "Failed to save template."
        }
        isSaving = false
    }
}
