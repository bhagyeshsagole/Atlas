import SwiftUI

// MARK: - StreakDetailSheet
// Opens when the user taps the streak pill in the Progress calendar header.

struct StreakDetailSheet: View {

    let streakWeeks: Int
    let allWorkouts: [ProgressWorkout]

    @Environment(\.dismiss) private var dismiss
    @State private var shareImage: UIImage?
    @State private var showShareSheet = false

    private let calendar = Calendar.current
    private let streakOrange = Color(hex: "FF9F0A")

    // MARK: - Computed Stats

    /// The start date of the streak (streakWeeks weeks ago, from start of current week)
    private var streakStartDate: Date {
        let startOfThisWeek = startOfWeek(for: Date())
        return calendar.date(byAdding: .day, value: -(streakWeeks - 1) * 7, to: startOfThisWeek) ?? Date()
    }

    /// Workouts that fall within the streak window
    private var streakWorkouts: [ProgressWorkout] {
        allWorkouts.filter { $0.startedAt >= streakStartDate }
    }

    private var totalWorkoutsInStreak: Int { streakWorkouts.count }

    /// Week with the most workouts
    private var bestWeek: (count: Int, weekOf: Date)? {
        var weekCounts: [(Date, Int)] = []
        var cursor = streakStartDate
        while cursor <= Date() {
            let next = calendar.date(byAdding: .day, value: 7, to: cursor) ?? cursor
            let count = streakWorkouts.filter { $0.startedAt >= cursor && $0.startedAt < next }.count
            if count > 0 { weekCounts.append((cursor, count)) }
            cursor = next
        }
        return weekCounts.max(by: { $0.1 < $1.1 }).map { ($0.1, $0.0) }
    }

    /// Most common workout type label
    private var mostCommonActivity: String {
        var typeCounts: [String: Int] = [:]
        for w in streakWorkouts {
            typeCounts[w.workoutType, default: 0] += 1
        }
        guard let top = typeCounts.max(by: { $0.value < $1.value })?.key else { return "—" }
        switch top {
        case "lift": return "Weight Training"
        case "run": return "Running"
        case "swim": return "Swimming"
        case "cycle": return "Cycling"
        default: return "Workout"
        }
    }

    private var avgPerWeek: Double {
        guard streakWeeks > 0 else { return 0 }
        return Double(totalWorkoutsInStreak) / Double(streakWeeks)
    }

    /// Monthly breakdown: last 4 months
    private var monthlyBreakdown: [(label: String, count: Int)] {
        let comps = calendar.dateComponents([.year, .month], from: Date())
        guard var monthStart = calendar.date(from: comps) else { return [] }
        var results: [(label: String, count: Int)] = []
        for _ in 0..<4 {
            guard let monthEnd = calendar.date(byAdding: .month, value: 1, to: monthStart) else { break }
            let count = allWorkouts.filter { $0.startedAt >= monthStart && $0.startedAt < monthEnd }.count
            let f = DateFormatter.cached("MMMM yyyy")
            if count > 0 { results.append((f.string(from: monthStart), count)) }
            monthStart = calendar.date(byAdding: .month, value: -1, to: monthStart) ?? monthStart
        }
        return results
    }

    private var insightText: String {
        if streakWeeks >= 40 {
            return "\(streakWeeks) weeks without missing a week. That's \(streakWeeks / 4) months of consistency. The kind of discipline that builds real, lasting fitness. Your body has adapted to regular training as a baseline, not an exception."
        } else if streakWeeks >= 20 {
            return "You've built a serious foundation. \(streakWeeks) consecutive weeks means training is no longer a decision. It's a default. That's an elite-level habit."
        } else if streakWeeks >= 10 {
            return "You've built a solid foundation. \(streakWeeks) consecutive weeks means training is becoming a habit, not a decision. Keep this momentum."
        } else if streakWeeks >= 5 {
            return "You're finding your rhythm. \(streakWeeks) straight weeks shows real commitment. The hardest part is behind you. Now it's about protecting the chain."
        } else {
            return "You're building momentum. Every week you show up adds to the foundation. Focus on not breaking the chain."
        }
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.Spacing.lg) {
                    Spacer().frame(height: Theme.Spacing.xs)

                    heroSection
                    statsSection
                    insightSection

                    if !monthlyBreakdown.isEmpty {
                        monthlySection
                    }

                    Spacer().frame(height: Theme.Spacing.xxl)
                }
                .padding(.horizontal, Theme.Spacing.md)
            }
            .atlasBackground()
            .navigationTitle("Your Streak")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Theme.textSecondary)
                            .symbolRenderingMode(.hierarchical)
                    }
                    .buttonStyle(.plain)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { renderAndShare() } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $showShareSheet) {
                if let image = shareImage {
                    ActivityShareSheet(items: [image])
                        .presentationBackground(Theme.background)
                }
            }
        }
    }

    // MARK: - Hero Section

    private var heroSection: some View {
        GlassEffectContainer {
            ZStack {
                // Subtle warm gradient background
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [streakOrange.opacity(0.18), streakOrange.opacity(0.04)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                VStack(spacing: 10) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(streakOrange)

                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text("\(streakWeeks)")
                            .font(Theme.Font.rounded(72, weight: .bold))
                            .foregroundStyle(streakOrange)
                        Text("weeks")
                            .font(Theme.Font.rounded(22, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.bottom, 8)
                    }

                    Text("Streak since \(streakSinceLabel)")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, Theme.Spacing.xl)
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            .glassEffect(.regular.tint(streakOrange.opacity(0.05)),
                         in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
        }
    }

    private var streakSinceLabel: String {
        let f = DateFormatter.cached("MMMM yyyy")
        return f.string(from: streakStartDate)
    }

    // MARK: - Stats Section

    private var statsSection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionHeader("YOUR STREAK")

            GlassEffectContainer {
                VStack(spacing: 0) {
                    let startF = DateFormatter.cached("MMM d, yyyy")
                    statRow(label: "Streak started", value: startF.string(from: streakStartDate))
                    rowDivider
                    statRow(label: "Total workouts", value: "\(totalWorkoutsInStreak)")
                    rowDivider
                    if let best = bestWeek {
                        let weekF = DateFormatter.cached("MMM d")
                        statRow(label: "Best week", value: "\(best.count) workouts · Week of \(weekF.string(from: best.weekOf))")
                        rowDivider
                    }
                    statRow(label: "Most trained", value: mostCommonActivity)
                    rowDivider
                    statRow(label: "Avg per week", value: String(format: "%.1f", avgPerWeek))
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    @ViewBuilder
    private func statRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, Theme.Spacing.md)
        .padding(.vertical, 14)
    }

    // MARK: - Insight Section

    private var insightSection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionHeader("WHAT THIS MEANS")

            GlassEffectContainer {
                VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: "trophy.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(streakOrange)
                            .frame(width: 28)
                        Text("Consistent athlete.")
                            .font(Theme.Font.headline)
                            .foregroundStyle(Theme.textPrimary)
                    }
                    Text(insightText)
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 36)
                }
                .padding(Theme.Spacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular.tint(streakOrange.opacity(0.05)),
                             in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    // MARK: - Monthly Breakdown

    private var monthlySection: some View {
        VStack(spacing: Theme.Spacing.sm) {
            sectionHeader("RECENT MONTHS")

            GlassEffectContainer {
                VStack(spacing: 0) {
                    ForEach(Array(monthlyBreakdown.enumerated()), id: \.offset) { idx, entry in
                        if idx > 0 { rowDivider }
                        statRow(label: entry.label, value: "\(entry.count) workouts")
                    }
                }
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous))
            }
        }
    }

    // MARK: - Share

    private func renderAndShare() {
        let card = StreakShareCard(
            streakWeeks: streakWeeks,
            streakSince: streakSinceLabel,
            totalWorkouts: totalWorkoutsInStreak,
            avgPerWeek: avgPerWeek,
            mostCommon: mostCommonActivity,
            insightText: insightText,
            streakOrange: streakOrange
        )
        let renderer = ImageRenderer(content: card
            .frame(width: 360)
            .padding(24)
            .background(Theme.background)
        )
        renderer.scale = 3
        if let image = renderer.uiImage {
            shareImage = image
            showShareSheet = true
        }
    }

    // MARK: - Helpers

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(Theme.Font.micro)
            .foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Spacing.xs)
    }

    private var rowDivider: some View {
        Divider()
            .background(Theme.textSecondary.opacity(0.12))
            .padding(.horizontal, Theme.Spacing.md)
    }

    private func startOfWeek(for date: Date) -> Date {
        let comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: comps) ?? date
    }
}

// MARK: - StreakShareCard (ImageRenderer target)

private struct StreakShareCard: View {
    let streakWeeks: Int
    let streakSince: String
    let totalWorkouts: Int
    let avgPerWeek: Double
    let mostCommon: String
    let insightText: String
    let streakOrange: Color

    var body: some View {
        VStack(spacing: 20) {
            // Hero
            ZStack {
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(LinearGradient(
                        colors: [streakOrange.opacity(0.22), streakOrange.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ))

                VStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(streakOrange)

                    HStack(alignment: .lastTextBaseline, spacing: 5) {
                        Text("\(streakWeeks)")
                            .font(Theme.Font.rounded(60, weight: .bold))
                            .foregroundStyle(streakOrange)
                        Text("weeks")
                            .font(Theme.Font.rounded(18, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.bottom, 6)
                    }

                    Text("Streak since \(streakSince)")
                        .font(Theme.Font.callout)
                        .foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
            }

            // Key stats
            VStack(spacing: 0) {
                shareStatRow(label: "Total workouts", value: "\(totalWorkouts)")
                Divider().background(Theme.textSecondary.opacity(0.12)).padding(.horizontal, 16)
                shareStatRow(label: "Avg per week", value: String(format: "%.1f", avgPerWeek))
                Divider().background(Theme.textSecondary.opacity(0.12)).padding(.horizontal, 16)
                shareStatRow(label: "Most trained", value: mostCommon)
            }
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.lg, style: .continuous)
                    .fill(streakOrange.opacity(0.06))
            )

            // Insight
            Text(insightText)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

            // Watermark
            HStack {
                Spacer()
                Text("Atlas")
                    .font(Theme.Font.rounded(11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary.opacity(0.5))
            }
        }
    }

    private func shareStatRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(Theme.Font.callout)
                .foregroundStyle(Theme.textSecondary)
            Spacer()
            Text(value)
                .font(Theme.Font.rounded(15, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
