import SwiftUI
import Supabase

struct WorkoutShareReviewSheet: View {

    let share: SocialShare
    @State var payload: WorkoutSharePayload
    let userId: String

    @Environment(\.dismiss) private var dismiss
    @State private var isSaving = false
    @State private var saved = false
    @State private var error: String? = nil
    @State private var showExercisePicker = false

    private var userUUID: UUID { UUID(uuidString: userId) ?? UUID() }

    var body: some View {
        NavigationStack {
            ZStack { Theme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: Theme.Spacing.lg) {
                        senderBanner

                        HStack {
                            Label(payload.title ?? "Workout", systemImage: "dumbbell.fill")
                                .font(Theme.Font.headline).foregroundStyle(Theme.textPrimary)
                            Spacer()
                            if let dur = payload.duration_seconds {
                                Text(formatDur(dur)).font(Theme.Font.micro)
                                    .foregroundStyle(Theme.textSecondary)
                            }
                        }

                        Text("Review and edit the sets below, then tap Save to log it as your own workout.")
                            .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)

                        ForEach(payload.exercises.indices, id: \.self) { exIdx in
                            ExerciseCardView(
                                exercise: $payload.exercises[exIdx],
                                onDelete: { payload.exercises.remove(at: exIdx) }
                            )
                        }

                        // Add exercise button
                        Button { showExercisePicker = true } label: {
                            HStack(spacing: Theme.Spacing.sm) {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(Theme.accent)
                                Text("Add Exercise")
                                    .font(Theme.Font.caption)
                                    .foregroundStyle(Theme.accent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(Theme.Spacing.md)
                            .background(Theme.accent.opacity(0.08),
                                        in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                        }
                        .buttonStyle(.plain)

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
                                    .background(Theme.cardBackground,
                                                in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            }
                            .buttonStyle(.plain)

                            Button { Task { await saveWorkout() } } label: {
                                Group {
                                    if isSaving { ProgressView().tint(.black) }
                                    else if saved { Label("Saved!", systemImage: "checkmark").font(Theme.Font.rounded(16, weight: .bold)) }
                                    else { Text("Save Workout").font(Theme.Font.rounded(16, weight: .bold)) }
                                }
                            }
                            .foregroundStyle(.black).frame(maxWidth: .infinity).frame(height: 50)
                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                            .disabled(isSaving || saved)
                        }
                    }
                    .padding(Theme.Spacing.md)
                }
            }
            .navigationTitle("Review Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .sheet(isPresented: $showExercisePicker) {
                ExercisePicker(
                    userId: userUUID,
                    alreadyAddedIds: Set(payload.exercises.compactMap { UUID(uuidString: $0.id) })
                ) { exercise in
                    let newEx = WorkoutSharePayload.ShareExercise(
                        id: exercise.id.uuidString,
                        name: exercise.name,
                        muscle_group: exercise.muscle_group,
                        sets: [WorkoutSharePayload.ShareExercise.ShareSet(
                            set_number: 1, weight_lb: nil, weight_kg: nil,
                            reps: nil, is_warmup: false, is_each_hand: false
                        )]
                    )
                    payload.exercises.append(newEx)
                }
                .presentationBackground(Theme.background)
            }
        }
    }

    private var senderBanner: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "square.and.arrow.down.fill")
                .foregroundStyle(Theme.accent)
            Text("Shared by \(share.sender?.displayTitle ?? "a friend")")
                .font(Theme.Font.caption).foregroundStyle(Theme.textSecondary)
            if let msg = share.message {
                Text("· \"\(msg)\"").font(Theme.Font.micro).foregroundStyle(Theme.accent).lineLimit(1)
            }
        }
        .padding(Theme.Spacing.sm)
        .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
    }

    private func saveWorkout() async {
        isSaving = true
        let db = SupabaseService.shared.client

        do {
            struct WorkoutInsert: Encodable {
                let user_id: String; let workout_type: String; let title: String?
                let started_at: String; let duration_seconds: Int?
            }
            struct WorkoutResult: Decodable { let id: String }
            let inserted: WorkoutResult = try await db
                .from("workouts")
                .insert(WorkoutInsert(user_id: userId, workout_type: payload.workout_type,
                                      title: payload.title, started_at: payload.started_at,
                                      duration_seconds: payload.duration_seconds))
                .select("id").single().execute().value

            for ex in payload.exercises {
                struct ExRow: Decodable { let id: String }
                let existing: [ExRow] = (try? await db.from("exercises")
                    .select("id").ilike("name", pattern: ex.name).limit(1)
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
                        .insert(ExInsert(name: ex.name, muscle_group: ex.muscle_group,
                                         category: "compound", is_default: false, created_by: userId))
                        .select("id").single().execute().value
                    exId = newEx.id
                }

                struct SetInsert: Encodable {
                    let workout_id: String; let exercise_id: String; let set_number: Int
                    let weight_lb: Double?; let weight_kg: Double?; let reps: Int?
                    let is_warmup: Bool; let is_each_hand: Bool
                }
                let setInserts = ex.sets.map { s in
                    SetInsert(workout_id: inserted.id, exercise_id: exId,
                              set_number: s.set_number, weight_lb: s.weight_lb,
                              weight_kg: s.weight_kg, reps: s.reps,
                              is_warmup: s.is_warmup, is_each_hand: s.is_each_hand)
                }
                try await db.from("workout_sets").insert(setInserts).execute()
            }

            try await SocialService.shared.respondToShare(shareId: share.id, accept: true, userId: userId)
            saved = true
            try? await Task.sleep(for: .seconds(1.2))
            dismiss()
        } catch {
            self.error = "Failed to save. Check your connection."
        }
        isSaving = false
    }

    private func formatDur(_ s: Int) -> String {
        let h = s/3600; let m = (s%3600)/60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

// MARK: - ExerciseCardView

private struct ExerciseCardView: View {
    @Binding var exercise: WorkoutSharePayload.ShareExercise
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Text(exercise.name)
                    .font(Theme.Font.rounded(15, weight: .bold)).foregroundStyle(Theme.textPrimary)
                if let mg = exercise.muscle_group {
                    Text(mg.capitalized).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.readinessRed)
                }
                .buttonStyle(.plain)
            }

            ForEach(exercise.sets.indices, id: \.self) { i in
                SetRowView(set: $exercise.sets[i])
            }
        }
        .padding(Theme.Spacing.md)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
    }
}

// MARK: - SetRowView (proper View so @State persists)

private struct SetRowView: View {
    @Binding var set: WorkoutSharePayload.ShareExercise.ShareSet

    @State private var weightText: String = ""
    @State private var repsText: String = ""

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text("Set \(set.set_number)")
                .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary).frame(width: 40)

            HStack(spacing: 3) {
                TextField("0", text: $weightText)
                    .font(Theme.Font.rounded(14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .keyboardType(.decimalPad)
                    .frame(width: 52)
                    .onChange(of: weightText) { _, v in set.weight_lb = Double(v) }
                Text("lb").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Theme.cardBackgroundElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.sm))

            Text("×").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)

            HStack(spacing: 3) {
                TextField("0", text: $repsText)
                    .font(Theme.Font.rounded(14, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                    .multilineTextAlignment(.center)
                    .keyboardType(.numberPad)
                    .frame(width: 40)
                    .onChange(of: repsText) { _, v in set.reps = Int(v) }
                Text("reps").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Theme.cardBackgroundElevated, in: RoundedRectangle(cornerRadius: Theme.Radius.sm))

            if set.is_warmup {
                Text("W").font(Theme.Font.micro).foregroundStyle(Theme.readinessYellow)
                    .padding(4).background(Theme.readinessYellow.opacity(0.1), in: Circle())
            }
            Spacer()
        }
        .onAppear {
            weightText = set.weight_lb.map {
                $0.truncatingRemainder(dividingBy: 1) == 0 ? String(Int($0)) : String($0)
            } ?? ""
            repsText = set.reps.map { String($0) } ?? ""
        }
    }
}
