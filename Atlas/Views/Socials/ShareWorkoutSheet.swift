import SwiftUI
import Auth
import Supabase

// Shown when tapping "Share" on a logged workout
struct ShareWorkoutSheet: View {

    let workoutId: String?
    let preselectedFriend: FriendProfile?

    init(workoutId: String? = nil, preselectedFriend: FriendProfile? = nil) {
        self.workoutId = workoutId
        self.preselectedFriend = preselectedFriend
    }

    @Environment(AuthViewModel.self) private var auth
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFriendIds: Set<String> = []
    @State private var message = ""
    @State private var isSending = false
    @State private var sent = false
    @State private var error: String? = nil
    @State private var workoutPayload: WorkoutSharePayload? = nil
    @State private var isLoadingWorkout = true

    private var social = SocialService.shared
    private var userId: String {
        guard case .authenticated(let user) = auth.authState else { return "" }
        return user.id.uuidString.lowercased()
    }

    var body: some View {
        NavigationStack {
            ZStack { Theme.background.ignoresSafeArea()
                if isLoadingWorkout {
                    ProgressView().tint(Theme.accent)
                } else {
                    content
                }
            }
            .navigationTitle("Share Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }.foregroundStyle(Theme.accent)
                }
            }
            .task { await loadWorkout() }
        }
    }

    private var content: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.lg) {
                // Workout preview
                if let p = workoutPayload {
                    workoutPreview(p)
                }

                // Friend picker
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Send To").font(Theme.Font.caption).fontWeight(.semibold)
                        .foregroundStyle(Theme.textSecondary)
                    if social.friends.isEmpty {
                        Text("No friends yet. Add some from the Friends tab.")
                            .font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                    } else {
                        ForEach(social.friends) { friendship in
                            if let profile = friendship.profile {
                                friendOption(profile, selected: selectedFriendIds.contains(profile.id)) {
                                    if selectedFriendIds.contains(profile.id) {
                                        selectedFriendIds.remove(profile.id)
                                    } else {
                                        selectedFriendIds.insert(profile.id)
                                    }
                                }
                            }
                        }
                    }
                }

                // Message
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    Text("Add a note (optional)").font(Theme.Font.caption)
                        .fontWeight(.semibold).foregroundStyle(Theme.textSecondary)
                    TextField("e.g. We crushed it today!", text: $message, axis: .vertical)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textPrimary)
                        .padding(Theme.Spacing.sm)
                        .background(Theme.cardBackground,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                        .lineLimit(3, reservesSpace: true)
                }

                if let err = error {
                    Text(err).font(Theme.Font.micro).foregroundStyle(Theme.readinessRed)
                }

                Button { Task { await send() } } label: {
                    if isSending {
                        ProgressView().tint(.black)
                    } else if sent {
                        Label("Sent!", systemImage: "checkmark").font(Theme.Font.rounded(16, weight: .bold))
                    } else {
                        let count = selectedFriendIds.count
                        Text(count > 1 ? "Share to \(count) friends" : "Share Workout")
                            .font(Theme.Font.rounded(16, weight: .bold))
                    }
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(canSend ? Theme.accent : Theme.textSecondary.opacity(0.3),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.md))
                .disabled(!canSend || isSending || sent)
                .overlay(alignment: .topTrailing) {
                    if selectedFriendIds.count > 1 {
                        Text("\(selectedFriendIds.count)")
                            .font(.system(size: 11, weight: .bold)).foregroundStyle(.black)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Theme.readinessRed, in: Capsule())
                            .offset(x: -8, y: -8)
                    }
                }
            }
            .padding(Theme.Spacing.md)
        }
    }

    private func workoutPreview(_ p: WorkoutSharePayload) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack {
                Image(systemName: "dumbbell.fill").foregroundStyle(Theme.metricSleep)
                Text(p.title ?? "Workout").font(Theme.Font.headline).foregroundStyle(Theme.textPrimary)
                Spacer()
                if let dur = p.duration_seconds {
                    Text(formatDur(dur)).font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                }
            }
            ForEach(p.exercises.prefix(4)) { ex in
                HStack {
                    Text("· \(ex.name)").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                    Spacer()
                    Text("\(ex.sets.count) sets").font(Theme.Font.micro).foregroundStyle(Theme.textSecondary)
                }
            }
            if p.exercises.count > 4 {
                Text("+\(p.exercises.count - 4) more").font(Theme.Font.micro)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(Theme.Spacing.md)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.Radius.md))
    }

    private func friendOption(_ profile: FriendProfile, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Theme.Spacing.sm) {
                Circle().fill(Theme.accent.opacity(0.2)).frame(width: 36, height: 36)
                    .overlay(Text(profile.initial).font(Theme.Font.rounded(14, weight: .bold))
                        .foregroundStyle(Theme.accent))
                Text(profile.displayTitle).font(Theme.Font.callout).foregroundStyle(Theme.textPrimary)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
            }
            .padding(Theme.Spacing.sm)
            .background(selected ? Theme.accent.opacity(0.08) : Theme.cardBackground,
                        in: RoundedRectangle(cornerRadius: Theme.Radius.sm))
        }
        .buttonStyle(.plain)
    }

    private var canSend: Bool { !selectedFriendIds.isEmpty && workoutPayload != nil }

    private func loadWorkout() async {
        if let preselectedFriend { selectedFriendIds.insert(preselectedFriend.id) }
        guard let wId = workoutId else { isLoadingWorkout = false; return }
        workoutPayload = await buildPayload(workoutId: wId)
        isLoadingWorkout = false
    }

    private func send() async {
        guard let payload = workoutPayload, !selectedFriendIds.isEmpty else { return }
        isSending = true
        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                for toId in selectedFriendIds {
                    group.addTask {
                        try await social.sendShare(
                            toUserId: toId, fromUserId: userId,
                            payload: .workout(payload), shareType: .workout,
                            message: message.isEmpty ? nil : message
                        )
                    }
                }
                try await group.waitForAll()
            }
            sent = true
            try? await Task.sleep(for: .seconds(1.5))
            dismiss()
        } catch { self.error = "Failed to share. Try again." }
        isSending = false
    }

    private func buildPayload(workoutId: String) async -> WorkoutSharePayload? {
        let db = SupabaseService.shared.client

        struct WorkoutRow: Codable {
            let id: String; let title: String?; let workout_type: String
            let started_at: String; let duration_seconds: Int?
        }
        struct SetRow: Codable {
            let set_number: Int; let weight_lb: Double?; let weight_kg: Double?
            let reps: Int?; let is_warmup: Bool; let is_each_hand: Bool; let exercise_id: String
        }
        struct ExRow: Codable { let id: String; let name: String; let muscle_group: String? }

        guard let workout: WorkoutRow = try? await db
            .from("workouts").select("id,title,workout_type,started_at,duration_seconds")
            .eq("id", value: workoutId).single().execute().value else { return nil }

        let sets: [SetRow] = (try? await db
            .from("workout_sets")
            .select("set_number,weight_lb,weight_kg,reps,is_warmup,is_each_hand,exercise_id")
            .eq("workout_id", value: workoutId).order("set_number").execute().value) ?? []

        let exIds = Array(Set(sets.map(\.exercise_id)))
        let exercises: [ExRow] = exIds.isEmpty ? [] : (try? await db
            .from("exercises").select("id,name,muscle_group")
            .in("id", values: exIds).execute().value) ?? []
        let exMap = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, $0) })

        var grouped: [String: [SetRow]] = [:]
        for s in sets { grouped[s.exercise_id, default: []].append(s) }

        let shareExercises = exIds.compactMap { exId -> WorkoutSharePayload.ShareExercise? in
            guard let ex = exMap[exId], let exSets = grouped[exId] else { return nil }
            return WorkoutSharePayload.ShareExercise(
                name: ex.name, muscle_group: ex.muscle_group,
                sets: exSets.map {
                    WorkoutSharePayload.ShareExercise.ShareSet(
                        set_number: $0.set_number, weight_lb: $0.weight_lb,
                        weight_kg: $0.weight_kg, reps: $0.reps,
                        is_warmup: $0.is_warmup, is_each_hand: $0.is_each_hand
                    )
                }
            )
        }

        return WorkoutSharePayload(
            title: workout.title, workout_type: workout.workout_type,
            started_at: workout.started_at, duration_seconds: workout.duration_seconds,
            exercises: shareExercises
        )
    }

    private func formatDur(_ s: Int) -> String {
        let h = s/3600; let m = (s%3600)/60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}
