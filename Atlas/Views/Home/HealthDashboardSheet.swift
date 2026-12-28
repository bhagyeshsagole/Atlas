import SwiftUI

/// The last week from Apple Health. Each row opens one reading over a day, a week, a month or a year.
struct HealthDashboardSheet: View {
    let metrics: HealthMetrics?
    let extended: ExtendedHealthMetrics
    @Environment(UserPreferences.self) private var prefs

    var body: some View {
        AtlasSheet("Health history") {
            let nights = extended.sleepTrend.suffix(7), hours = nights.map(\.value), average = extended.sleepTrend.average
            PageLead(picture: .columns(week(nights).map { .init($0.map { min($0 / 10, 1) }, .sleep, usual: 0.7...0.9) }, rows: 10, thick: 3, gap: 1, palette: Look.shared.palette), meaning: "Hours slept on each of the last seven nights",
                     figure: average.map(Words.hours), note: "a night on average",
                     sentence: hours.isEmpty ? "No nights with sleep in Apple Health this week." : "\(hours.filter { $0 >= 7 }.count) of \(TrendWords.count(hours.count, "night", "nights")) had seven hours or more.", tallest: 110)
            AtlasSection("Recovery") {
                VStack(spacing: 0) {
                    row(.sleep, extended.sleepTrend)
                    row(.rhr, extended.rhrTrend)
                    row(.hrv, extended.hrvTrend)
                    row(.respiratoryRate, extended.respiratoryTrend)
                }
            }
            AtlasSection("Movement and body") {
                VStack(spacing: 0) {
                    row(.steps, extended.stepsTrend)
                    row(.activeCals, extended.activeCalsTrend)
                    row(.workoutLoad(count: extended.recentWorkoutCount), [])
                    row(.bodyWeight, extended.bodyMassTrend)
                    row(.vo2Max, [])
                }
            }
        }
    }

    /// The last seven days, with an open place for a night without a reading.
    private func week(_ nights: ArraySlice<(date: Date, value: Double)>) -> [Double?] {
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0 - 6, to: today) }.map { day in nights.first { calendar.isDate($0.date, inSameDayAs: day) }?.value }
    }

    private func row(_ metric: MetricDetailSheet.Metric, _ trend: [(date: Date, value: Double)]) -> some View {
        let value = reading(metric)
        return NavigationLink { MetricPage(metric: metric, currentValue: value ?? "", extended: extended) } label: {
            AtlasRow(metric.title, detail: trend.count > 1 ? trend.average.map { "\(metric.amount($0, isPounds: prefs.weightUnit == "lb")) on average" } : nil, value: value ?? "No reading", opens: true)
        }
        .buttonStyle(PressStyle())
    }

    private func reading(_ metric: MetricDetailSheet.Metric) -> String? {
        let value: Double? = switch metric {
        case .sleep: metrics?.sleepHours
        case .rhr: metrics?.restingHeartRate
        case .hrv: metrics?.hrvMS
        case .steps: extended.stepsTrend.last?.value
        case .activeCals: extended.activeCalsTrend.last?.value
        case .bodyWeight: extended.bodyMassKg
        case .vo2Max: extended.vo2Max
        case .respiratoryRate: extended.respiratoryRate
        case .workoutLoad: extended.recentWorkoutCount > 0 ? Double(extended.recentWorkoutCount) : nil
        }
        return value.map { metric.amount($0, isPounds: prefs.weightUnit == "lb") }
    }
}
