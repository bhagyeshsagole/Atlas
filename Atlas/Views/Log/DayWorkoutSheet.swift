import SwiftUI
import Supabase

// MARK: - DayWorkoutSheet
// Shows workouts for a specific day from the Last 7 Days row.

struct DayWorkoutSheet: View {

    let date: Date
    let userId: UUID
    var onWorkoutSaved: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var selectedWorkout: WorkoutFeedItem? = nil
    @State private var dayWorkouts: [WorkoutRow]
    @State private var showWorkoutPicker = false

    init(
        date: Date,
        workouts: [WorkoutRow],
        userId: UUID,
        onWorkoutSaved: (() -> Void)? = nil
    ) {
        self.date = date
        self.userId = userId
        self.onWorkoutSaved = onWorkoutSaved
        _dayWorkouts = State(initialValue: workouts)
    }

    private var dayTitle: String {
        let f = DateFormatter.cached("EEEE, MMM d")
        return f.string(from: date)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.md) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    if dayWorkouts.isEmpty {
                        emptyState
                    } else {
                        VStack(spacing: Theme.Spacing.xs) {
                            ForEach(dayWorkouts, id: \.id) { workout in
                                workoutRow(workout)
                            }
                        }
                        .padding(.horizontal, Theme.Spacing.md)
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
            }
            .atlasBackground()
            .navigationTitle(dayTitle)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedWorkout) { item in
                WorkoutDetailView(item: item, userId: userId) {}
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Done") { dismiss() }.tint(Theme.accent)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showWorkoutPicker = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .tint(Theme.accent)
                }
            }
            .fullScreenCover(
                isPresented: $showWorkoutPicker,
                onDismiss: {
                    Task {
                        await reloadDayWorkouts()
                        onWorkoutSaved?()
                    }
                }
            ) {
                WorkoutPickerSheet(userId: userId, targetDate: date) {
                    Task {
                        await reloadDayWorkouts()
                        onWorkoutSaved?()
                    }
                }
                .presentationBackground(Theme.background)
            }
            .task {
                await reloadDayWorkouts()
            }
        }
        .presentationBackground(Theme.background)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Workout Row

    private func workoutRow(_ row: WorkoutRow) -> some View {
        Button {
            selectedWorkout = asFeedItem(row)
        } label: {
            HStack(spacing: Theme.Spacing.md) {
                ZStack {
                    Circle()
                        .fill(typeColor(row.workout_type).opacity(0.18))
                        .frame(width: 44, height: 44)
                    Image(systemName: typeIcon(row.workout_type))
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(typeColor(row.workout_type))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(typeLabel(row.workout_type, subtype: row.workout_subtype))
                        .font(Theme.Font.headline)
                        .foregroundStyle(Theme.textPrimary)
                    if let duration = formattedDuration(row) {
                        Text(duration)
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.textSecondary)
                    }
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.8))
            }
            .padding(Theme.Spacing.md)
            .background(Theme.textSecondary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: Theme.Spacing.sm) {
            Image(systemName: "figure.mixed.cardio")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text("No workouts logged")
                .font(Theme.Font.headline)
                .foregroundStyle(Theme.textSecondary)
            Button {
                showWorkoutPicker = true
            } label: {
                Label("Add Workout", systemImage: "plus")
                    .font(Theme.Font.callout)
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 4)
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.xl)
        .padding(.horizontal, Theme.Spacing.md)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        .padding(.horizontal, Theme.Spacing.md)
    }

    // MARK: - Helpers

    private func typeIcon(_ type: String) -> String {
        switch type {
        case "lift":    return "dumbbell.fill"
        case "run":     return "figure.run"
        case "swim":    return "figure.pool.swim"
        case "stretch": return "figure.flexibility"
        case "climb":   return "figure.climbing"
        default:        return "bolt.fill"
        }
    }

    private func typeColor(_ type: String) -> Color {
        switch type {
        case "lift":    return Theme.accentLifting
        case "run":     return Theme.accentRunning
        case "stretch": return Theme.accentStretching
        case "climb":   return Color(hex: "C8A97E")
        default:        return Theme.accent
        }
    }

    private func typeLabel(_ type: String, subtype: String?) -> String {
        let base: String
        switch type {
        case "lift":    base = "Weight Training"
        case "climb":   base = "Rock Climbing"
        case "stretch": base = "Stretching"
        case "run":     base = "Run"
        case "swim":    base = "Swim"
        default:        base = type.prefix(1).uppercased() + type.dropFirst()
        }
        guard let sub = subtype, !sub.isEmpty else { return base }
        let s = sub.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return "\(s) \(base)"
    }

    private func formattedDuration(_ row: WorkoutRow) -> String? {
        guard let secs = durationSeconds(row), secs > 0 else { return nil }
        let mins = secs / 60
        if mins < 60 { return "\(mins) min" }
        return "\(mins / 60)h \(mins % 60)m"
    }

    private func asFeedItem(_ row: WorkoutRow) -> WorkoutFeedItem {
        let start = parseISODate(row.started_at) ?? Date()
        let end = row.ended_at.flatMap(parseISODate)
        let duration = durationSeconds(row)
        return WorkoutFeedItem(
            id: row.id,
            workoutType: row.workout_type,
            workoutSubtype: row.workout_subtype,
            title: typeLabel(row.workout_type, subtype: row.workout_subtype),
            startedAt: start,
            endedAt: end,
            durationSeconds: duration,
            caloriesBurned: nil,
            source: .atlas,
            runStats: nil,
            liftStats: nil,
            notes: nil,
            appleHealthId: nil
        )
    }

    private func durationSeconds(_ row: WorkoutRow) -> Int? {
        guard let endStr = row.ended_at,
              let start = parseISODate(row.started_at),
              let end = parseISODate(endStr) else { return nil }
        return Int(max(0, end.timeIntervalSince(start)))
    }

    private func parseISODate(_ value: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: value) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: value)
    }

    private func reloadDayWorkouts() async {
        let range = dayRange(for: date)
        let rows: [WorkoutRow] = (try? await SupabaseService.shared.client
            .from("workouts")
            .select("id, user_id, workout_type, workout_subtype, started_at, ended_at")
            .eq("user_id", value: userId.atlasId)
            .gte("started_at", value: isoString(range.start))
            .lt("started_at", value: isoString(range.end))
            .order("started_at", ascending: false)
            .execute()
            .value) ?? []
        dayWorkouts = rows
    }

    private func dayRange(for date: Date) -> (start: Date, end: Date) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return (start, end)
    }

    private func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
