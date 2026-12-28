import SwiftUI
import WidgetKit

/// How long have I kept training? The number, and the days behind it.
struct StreakGlance: View {
    let snapshot: WidgetSnapshot?
    let now: Date
    let size: GlanceSize
    @Environment(\.glance) private var style

    private var weeks: Int? { snapshot?.streak(at: now) }

    var body: some View {
        switch size {
        case .small: small
        case .medium: medium
        case .large, .tall: large
        }
    }

    private var number: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let weeks {
                Text("\(weeks)").font(.system(.largeTitle, weight: .light).monospacedDigit())
                Text(weeks == 1 ? "week with training" : "weeks in a row").font(.caption).foregroundStyle(style.soft)
            } else {
                Text("Open Atlas to update your streak.").font(.subheadline)
            }
        }
        .lineLimit(weeks == nil ? 3 : 1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) { number; Spacer(minLength: 0); GlanceRing(size: 16) }
            Spacer(minLength: 6)
            GlanceWeek(kind: .training, days: snapshot?.last7Days ?? [], now: now, size: 16, isLinked: false)
            if let last = snapshot?.lastWorkout {
                Spacer(minLength: 6)
                Label(last.title, systemImage: GlanceSport.symbol(last.workoutType)).font(.caption).lineLimit(1)
            }
        }
        .padding(14)
    }

    private var medium: some View {
        HStack(spacing: 18) {
            VStack(alignment: .leading) { GlanceRing(size: 16); Spacer(minLength: 0); number }.fixedSize(horizontal: weeks != nil, vertical: false)
            GlanceWeek(kind: .training, days: snapshot?.last7Days ?? [], now: now, size: 27)
        }
        .padding(16)
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) { number; Spacer(minLength: 0); GlanceRing(size: 18) }
            Spacer(minLength: 8)
            GlanceMonth(role: .training, now: now, size: 34, form: { day($0)?.workoutTypes.isEmpty == false ? .full : .open }, symbol: { day($0)?.lastWorkoutType.map(GlanceSport.symbol) }) { date in
                let types = day(date)?.workoutTypes ?? []
                return types.isEmpty ? "No workout" : types.map(GlanceSport.name).joined(separator: ", ")
            }
        }
        .padding(16)
    }

    private func day(_ date: Date) -> DaySummary? { snapshot?.monthDays.first { Calendar.current.isDate($0.date, inSameDayAs: date) } }
}
