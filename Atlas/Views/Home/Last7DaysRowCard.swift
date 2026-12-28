import SwiftUI

// MARK: - Last7DaysRowCard

struct Last7DaysRowCard: View {

    let workouts: [WorkoutRow]
    let userId: UUID
    let goals: NutritionGoals?
    var nutritionStatus: [Date: NutritionDayStatus] = [:]
    var onWorkoutSaved: (() -> Void)? = nil

    @State private var selectedNutritionDay: Date? = nil
    @State private var selectedWorkoutDay: Date? = nil

    /// The 7 calendar days ending today (oldest → newest)
    private var days: [Date] {
        let cal = Calendar.current
        return (0..<7).reversed().compactMap {
            cal.date(byAdding: .day, value: -$0, to: cal.startOfDay(for: Date()))
        }
    }

    var body: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                Text("Last 7 Days")
                    .font(Theme.Font.headline)
                    .foregroundStyle(Theme.textPrimary)

                // ── Row 1: Training ───────────────────────────────────────
                HStack(alignment: .center, spacing: 0) {
                    rowLabel("Training")
                    ForEach(days, id: \.self) { day in
                        Button {
                            selectedWorkoutDay = day
                        } label: {
                            DayIndicator(
                                date: day,
                                dayWorkouts: workoutsOn(day),
                                isToday: Calendar.current.isDateInToday(day)
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // ── Row 2: Nutrition ──────────────────────────────────────
                HStack(alignment: .center, spacing: 0) {
                    rowLabel("Nutrition")
                    ForEach(days, id: \.self) { day in
                        Button {
                            selectedNutritionDay = day
                        } label: {
                            NutritionDot(
                                status: goals == nil && (nutritionStatus[day] ?? .noData) != .noData ? .inProgress : nutritionStatus[day] ?? .noData,
                                isToday: Calendar.current.isDateInToday(day)
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                    }
                }

                // ── Legend ────────────────────────────────────────────────
                if goals != nil { legendRow }
            }
            .padding(Theme.Spacing.md)
            .atlasCard()
        }
        // Nutrition day tap → DayNutritionSheet
        .sheet(item: Binding(
            get: { selectedNutritionDay.map { IdentifiableDate($0) } },
            set: { selectedNutritionDay = $0?.date }
        )) { item in
            DayNutritionSheet(date: item.date, userId: userId, goals: goals)
                .presentationBackground { AtlasRoom() }
        }
        // Workout day tap → DayWorkoutSheet
        .sheet(item: Binding(
            get: { selectedWorkoutDay.map { IdentifiableDate($0) } },
            set: { selectedWorkoutDay = $0?.date }
        )) { item in
            DayWorkoutSheet(
                date: item.date,
                workouts: workoutsOn(item.date),
                userId: userId,
                onWorkoutSaved: onWorkoutSaved
            )
            .presentationBackground { AtlasRoom() }
        }
    }

    // MARK: - Legend

    private var legendRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider()
                .background(Theme.textSecondary.opacity(0.15))

            HStack(spacing: Theme.Spacing.md) {
                legendDot(color: Theme.readinessGreen, label: "On target")
                legendDot(color: Theme.readinessYellow, label: "Partial")
                legendDot(color: Theme.readinessRed, label: "Off target")
                Spacer()
            }

            Text(legendGoalText)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary.opacity(0.7))
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(Theme.Font.micro)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private var legendGoalText: String {
        let floor   = goals?.calorieFloor ?? 1600
        let ceiling = goals?.daily_calorie_target ?? 2200
        let protein = goals?.daily_protein_target_g ?? 160
        return "\(floor)–\(ceiling) cal range · \(protein)g protein minimum"
    }

    // MARK: - Helpers

    private func rowLabel(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .frame(width: 52, alignment: .leading)
            .lineLimit(1)
    }

    private func workoutsOn(_ date: Date) -> [WorkoutRow] {
        let cal = Calendar.current
        return workouts.filter { row in
            guard let d = isoDate(row.started_at) else { return false }
            return cal.isDate(d, inSameDayAs: date)
        }
    }

    private func isoDate(_ string: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: string) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: string)
    }
}

// MARK: - IdentifiableDate (for .sheet(item:))

private struct IdentifiableDate: Identifiable {
    let id: Date
    var date: Date { id }
    init(_ date: Date) { self.id = date }
}

// MARK: - DayIndicator (workout)

private struct DayIndicator: View {
    let date: Date
    let dayWorkouts: [WorkoutRow]
    let isToday: Bool

    private var dayLabel: String {
        let f = DateFormatter.cached("EEE")
        return f.string(from: date).uppercased()
    }

    private var hasWorkout: Bool { !dayWorkouts.isEmpty }
    private var count: Int { dayWorkouts.count }
    private var primaryType: String? { dayWorkouts.first?.workout_type }

    private var icon: String {
        switch primaryType {
        case "run":  return "figure.run"
        case "swim": return "figure.pool.swim"
        case "lift": return "dumbbell.fill"
        default:     return "bolt.fill"
        }
    }

    private var fillColor: Color {
        switch primaryType {
        case "run":  return Theme.accentRunning
        case "lift": return Theme.accentLifting
        default:     return Theme.accent
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            Text(dayLabel)
                .font(Theme.Font.micro)
                .foregroundStyle(isToday ? Theme.accent : Theme.textSecondary)

            ZStack {
                Circle()
                    .fill(hasWorkout ? fillColor : Color.clear)
                    .frame(width: 30, height: 30)
                Circle()
                    .strokeBorder(
                        isToday ? Theme.accent : (hasWorkout ? fillColor : Theme.textSecondary.opacity(0.3)),
                        lineWidth: isToday ? 2 : 1
                    )
                    .frame(width: 30, height: 30)
                if hasWorkout {
                    Image(systemName: icon)
                        .font(Theme.Font.rounded(12, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                }
            }
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text("\(count)")
                        .font(Theme.Font.rounded(9, weight: .bold))
                        .foregroundStyle(Theme.onAccent)
                        .frame(width: 14, height: 14)
                        .background(Theme.accent, in: Circle())
                        .offset(x: 4, y: -4)
                }
            }
            // Tappable indicator when there's a workout
            .overlay(alignment: .bottom) {
                if hasWorkout {
                    Circle()
                        .fill(fillColor)
                        .frame(width: 4, height: 4)
                        .offset(y: 8)
                }
            }
        }
    }
}

// MARK: - NutritionDot

private struct NutritionDot: View {
    let status: NutritionDayStatus
    let isToday: Bool

    var body: some View {
        VStack(spacing: 6) {
            Color.clear.frame(height: 14) // matches DayIndicator day-label height

            ZStack {
                if status.isFilled {
                    Circle()
                        .fill(status.color)
                        .frame(width: 30, height: 30)
                        .shadow(
                            color: status == .green ? Theme.readinessGreen.opacity(0.35) : .clear,
                            radius: 4
                        )
                }

                if isToday && status != .noData {
                    // Dashed border = in-progress today
                    Circle()
                        .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                        .foregroundStyle(status.color)
                        .frame(width: 30, height: 30)
                } else {
                    Circle()
                        .strokeBorder(
                            status.isFilled
                                ? status.color.opacity(0.6)
                                : Theme.textSecondary.opacity(0.2),
                            lineWidth: 1
                        )
                        .frame(width: 30, height: 30)
                }
            }
        }
    }
}

#Preview {
    ZStack {
        AtlasRoom()
        let cal = Calendar.current
        let sampleWorkouts: [WorkoutRow] = [
            WorkoutRow(id: UUID(), user_id: UUID(), workout_type: "lift", workout_subtype: "push",
                       started_at: ISO8601DateFormatter().string(from: cal.date(byAdding: .day, value: -5, to: Date())!),
                       ended_at: nil),
            WorkoutRow(id: UUID(), user_id: UUID(), workout_type: "run", workout_subtype: nil,
                       started_at: ISO8601DateFormatter().string(from: cal.date(byAdding: .day, value: -3, to: Date())!),
                       ended_at: nil),
        ]
        let sampleNutrition: [Date: NutritionDayStatus] = {
            var d: [Date: NutritionDayStatus] = [:]
            let today = cal.startOfDay(for: Date())
            d[today] = .inProgress
            d[cal.date(byAdding: .day, value: -1, to: today)!] = .green
            d[cal.date(byAdding: .day, value: -2, to: today)!] = .yellow
            d[cal.date(byAdding: .day, value: -3, to: today)!] = .red
            return d
        }()
        Last7DaysRowCard(
            workouts: sampleWorkouts,
            userId: UUID(),
            goals: nil,
            nutritionStatus: sampleNutrition
        )
        .padding()
    }
}
