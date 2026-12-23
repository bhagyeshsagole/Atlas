import ActivityKit
import SwiftUI
import WidgetKit

// MARK: - Atlas ring logo mark (mirrors the app icon ring shape)

struct AtlasLogoMark: View {
    var size: CGFloat = 14
    var body: some View {
        Circle()
            .stroke(.primary, lineWidth: size * 0.18)
            .frame(width: size * 0.84, height: size * 0.84)
            .frame(width: size, height: size)
    }
}

// MARK: - Widget Bundle

@main
struct AtlasWidgetBundle: WidgetBundle {
    var body: some Widget {
        WorkoutLiveActivityWidget()

        QuickStartWidget()
        WorkoutGroupWidget()
        NutritionWidget()
        TemplateQuickStartWidget()
        DailyAthleteProfileWidget()
        WeeklyAthleteProfileWidget()
        SocialActivityWidget()

        if #available(iOS 27.0, *) {
            TodayExtraLargeWidget()
            ThisWeekExtraLargeWidget()
        }
    }
}

// MARK: - Live Activity Widget

struct WorkoutLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            Group {
                if context.state.activityKind == "climb" {
                    ClimbingLockScreenView(context: context)
                } else {
                    WorkoutLockScreenView(context: context)
                }
            }
            .widgetURL(URL(string: "atlas://workout/resume")!)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    if context.state.activityKind == "climb" {
                        ClimbExpandedLeading(context: context)
                    } else {
                        WorkoutExpandedLeading(context: context)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.activityKind == "climb" {
                        ClimbExpandedTrailing(context: context)
                    } else {
                        WorkoutExpandedTrailing(context: context)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if context.state.activityKind == "climb" {
                        ClimbExpandedBottom(context: context)
                    } else {
                        WorkoutExpandedBottom(context: context)
                    }
                }
            } compactLeading: {
                if context.state.activityKind == "climb" {
                    AtlasLogoMark(size: 14)
                        .padding(.horizontal, 4)
                } else {
                    AtlasLogoMark(size: 14)
                        .padding(.horizontal, 4)
                }
            } compactTrailing: {
                if context.state.activityKind == "climb" {
                    Text("S: \(context.state.climbSends) A: \(context.state.climbAttempts)")
                        .font(.system(size: 11, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                } else {
                    let pct = context.state.totalSetsPlanned > 0
                        ? Int(Double(context.state.setsCompleted) / Double(context.state.totalSetsPlanned) * 100)
                        : 0
                    Text("\(pct)%")
                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                }
            } minimal: {
                AtlasLogoMark(size: 12)
            }
            .widgetURL(URL(string: "atlas://workout/resume")!)
        }
    }
}

// MARK: - Climbing Dynamic Island

private struct ClimbExpandedLeading: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(context.state.climbSends)")
                .font(.system(size: 24, weight: .black).monospacedDigit())
                .foregroundStyle(.white)
            Text("sends")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.leading, 10)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

private struct ClimbExpandedTrailing: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("\(context.state.climbAttempts)")
                .font(.system(size: 24, weight: .black).monospacedDigit())
                .foregroundStyle(.white)
            Text("attempts")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.trailing, 10)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

private struct ClimbExpandedBottom: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                AtlasLogoMark(size: 14)
                Text(context.attributes.workoutName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
                Spacer()
                if let top = context.state.climbTop {
                    Text("Top \(top)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 6) {
                ForEach(context.state.recentClimbs.prefix(3)) { climb in
                    ClimbIslandChip(climb: climb)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }
}

private struct ClimbIslandChip: View {
    let climb: WorkoutActivityAttributes.ContentState.ClimbRow

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
            Text(climb.color.map { "\(climb.grade) \($0)" } ?? climb.grade)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("\(climb.attempts)a")
                .foregroundStyle(.white.opacity(0.55))
        }
        .font(.system(size: 10, weight: .bold).monospacedDigit())
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(routeColor.opacity(0.3), in: Capsule())
        .overlay(Capsule().stroke(routeColor.opacity(0.65), lineWidth: 1))
    }

    private var icon: String {
        switch climb.result {
        case "flash": return "bolt.fill"
        case "send": return "checkmark"
        default: return "xmark"
        }
    }

    private var routeColor: Color {
        climb.color.map(climbingColor) ?? Color(hex: "C8A97E")
    }
}

// MARK: - Climbing Lock Screen / Banner View

private struct ClimbingLockScreenView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AtlasLogoMark(size: 16)
                Text(context.attributes.workoutName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }

            HStack(spacing: 10) {
                ClimbStatBlock(value: "\(context.state.climbSends)", label: "sends")
                ClimbStatBlock(value: "\(context.state.climbAttempts)", label: "attempts")
                ClimbStatBlock(value: context.state.climbTop ?? "-", label: "top")
            }

            if context.state.recentClimbs.isEmpty {
                Text("Ready to log your first climb")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
            } else {
                VStack(spacing: 6) {
                    ForEach(context.state.recentClimbs.prefix(3)) { climb in
                        HStack(spacing: 8) {
                            Image(systemName: resultIcon(climb.result))
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(climb.color.map(climbingColor) ?? .white)
                                .frame(width: 16)
                            Text(climb.color.map { "\(climb.grade) · \($0)" } ?? climb.grade)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(climb.color.map(climbingColor) ?? .white)
                                .lineLimit(1)
                            Spacer()
                            Text("\(climb.resultLabel) · \(climb.attempts) att")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.black.opacity(0.9))
    }

    private func resultIcon(_ result: String) -> String {
        switch result {
        case "flash": return "bolt.fill"
        case "send": return "checkmark.circle.fill"
        default: return "xmark.circle.fill"
        }
    }
}

private func climbingColor(_ name: String) -> Color {
    switch name {
    case "White":  return Color.white
    case "Yellow": return Color.yellow
    case "Orange": return Color.orange
    case "Green":  return Color.green
    case "Blue":   return Color(red: 0.2, green: 0.5, blue: 1.0)
    case "Red":    return Color.red
    case "Purple": return Color.purple
    case "Brown":  return Color(red: 0.6, green: 0.35, blue: 0.15)
    case "Black":  return Color(white: 0.45)
    case "Pink":   return Color.pink
    default:       return Color(red: 0.78, green: 0.66, blue: 0.49)
    }
}

private struct ClimbStatBlock: View {
    let value: String
    let label: String

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 16, weight: .black).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Expanded Dynamic Island: Leading

private struct WorkoutExpandedLeading: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        HStack(spacing: 6) {
            AtlasLogoMark(size: 16)
            Text(context.attributes.workoutName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.leading, 4)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Expanded Dynamic Island: Trailing — completion ring + sets/reps

private struct WorkoutExpandedTrailing: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    private var pct: Int {
        guard context.state.totalSetsPlanned > 0 else { return 0 }
        return Int(Double(context.state.setsCompleted) / Double(context.state.totalSetsPlanned) * 100)
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                Circle()
                    .stroke(.white.opacity(0.15), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(CGFloat(pct) / 100.0, 1.0))
                    .stroke(.white, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut, value: pct)
            }
            .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text("\(context.state.totalSets) sets")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white)
                Text("\(context.state.totalReps) reps")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.trailing, 6)
        .frame(maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Expanded Dynamic Island: Bottom — % progress

private struct WorkoutExpandedBottom: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    private var pct: Int {
        guard context.state.totalSetsPlanned > 0 else { return 0 }
        return Int(Double(context.state.setsCompleted) / Double(context.state.totalSetsPlanned) * 100)
    }

    var body: some View {
        HStack(spacing: 10) {
            Text("\(pct)%")
                .font(.system(size: 26, weight: .black).monospacedDigit())
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 2) {
                Text("complete")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text("\(context.state.setsCompleted) / \(context.state.totalSetsPlanned) Workouts done")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.35))
            }

            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }
}

// MARK: - Lock Screen / Banner View

struct WorkoutLockScreenView: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {

            // ── Header: ring logo + workout name ─────────────────────────
            HStack(spacing: 8) {
                AtlasLogoMark(size: 16)
                Text(context.attributes.workoutName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer()
            }

            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(height: 0.5)

            // ── Current exercise name ─────────────────────────────────────
            if context.state.currentExercise.isEmpty {
                Text("Workout in progress…")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.45))
            } else {
                Text(context.state.currentExercise)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                // ── Last logged set ───────────────────────────────────────
                let doneSets = context.state.currentExerciseSets.filter(\.isDone)
                if let lastSet = doneSets.last {
                    HStack(spacing: 6) {
                        Text("S\(lastSet.setNumber):")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.5))
                        Text(setDetail(lastSet))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(doneSets.count) set\(doneSets.count == 1 ? "" : "s") done")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.35))
                    }
                } else {
                    Text("No sets logged yet")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.35))
                }

                // ── Next exercise (upcoming, faded) ──────────────────────
                let log = context.state.exerciseLog
                if let currentIdx = log.firstIndex(where: { $0.exerciseName == context.state.currentExercise }),
                   currentIdx + 1 < log.count {
                    let next = log[currentIdx + 1]
                    HStack(spacing: 4) {
                        Text("Next:")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.25))
                        Text(next.exerciseName)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.white.opacity(0.25))
                            .lineLimit(1)
                    }
                    .padding(.top, 2)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.black.opacity(0.9))
    }

    private func setDetail(_ s: WorkoutActivityAttributes.ContentState.SetRow) -> String {
        let weight: String
        if let lb = s.weightLb, lb > 0 {
            weight = lb.truncatingRemainder(dividingBy: 1) == 0
                ? "\(Int(lb)) lb"
                : String(format: "%.1f lb", lb)
        } else {
            weight = "Bw"
        }
        if let reps = s.reps { return "\(weight) × \(reps)" }
        return weight
    }
}
