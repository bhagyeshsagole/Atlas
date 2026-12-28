import SwiftUI

// MARK: - StatsPeriod

enum StatsPeriod: String, CaseIterable, Equatable {
    case week    = "Week"
    case month   = "Month"
    case year    = "Year"
    case overall = "12 mo"

    func trainingPeriod(anchor: Date) -> TrainingPeriod {
        let length: TrainingPeriod.Length = switch self {
        case .week: .week
        case .month: .month
        case .year: .year
        case .overall: .overall
        }
        return TrainingPeriod(length: length, anchor: anchor)
    }

    // MARK: Date helpers

    /// Returns [start, end) — end is exclusive.
    func dateRange(anchor: Date) -> (start: Date, end: Date) {
        var cal = Calendar.current
        cal.firstWeekday = 2   // Monday
        switch self {
        case .week:
            let weekday  = cal.component(.weekday, from: anchor)
            let daysBack = (weekday - 2 + 7) % 7
            let monday   = cal.date(byAdding: .day, value: -daysBack,
                                     to: cal.startOfDay(for: anchor)) ?? anchor
            let nextMon  = cal.date(byAdding: .weekOfYear, value: 1, to: monday) ?? monday
            return (monday, nextMon)
        case .month:
            let comps = cal.dateComponents([.year, .month], from: anchor)
            let start = cal.date(from: comps) ?? anchor
            let end   = cal.date(byAdding: .month, value: 1, to: start) ?? anchor
            return (start, end)
        case .year:
            let comps = cal.dateComponents([.year], from: anchor)
            let start = cal.date(from: comps) ?? anchor
            let end   = cal.date(byAdding: .year, value: 1, to: start) ?? anchor
            return (start, end)
        case .overall:
            let period = TrainingPeriod(length: .overall, anchor: anchor).interval()
            return (period.start, period.end)
        }
    }

    func label(anchor: Date) -> String {
        var cal = Calendar.current; cal.firstWeekday = 2
        switch self {
        case .week:
            let (start, end) = dateRange(anchor: anchor)
            let lastDay = cal.date(byAdding: .day, value: -1, to: end) ?? end
            let isOneMonth = cal.isDate(start, equalTo: lastDay, toGranularity: .month)
            return "\(start.formatted(.dateTime.month(.abbreviated).day())) to \(lastDay.formatted(isOneMonth ? .dateTime.day() : .dateTime.month(.abbreviated).day()))"
        case .month:
            return anchor.formatted(.dateTime.month(.wide).year())
        case .year:
            return anchor.formatted(.dateTime.year())
        case .overall:
            return "Last 12 months"
        }
    }

    func previous(from anchor: Date) -> Date {
        var cal = Calendar.current; cal.firstWeekday = 2
        switch self {
        case .week:    return cal.date(byAdding: .weekOfYear, value: -1, to: anchor) ?? anchor
        case .month:   return cal.date(byAdding: .month,      value: -1, to: anchor) ?? anchor
        case .year:    return cal.date(byAdding: .year,        value: -1, to: anchor) ?? anchor
        case .overall: return anchor
        }
    }

    func next(from anchor: Date) -> Date {
        var cal = Calendar.current; cal.firstWeekday = 2
        switch self {
        case .week:    return cal.date(byAdding: .weekOfYear, value: 1, to: anchor) ?? anchor
        case .month:   return cal.date(byAdding: .month,      value: 1, to: anchor) ?? anchor
        case .year:    return cal.date(byAdding: .year,        value: 1, to: anchor) ?? anchor
        case .overall: return anchor
        }
    }

    /// Returns false when the next period would start in the future.
    func canGoForward(anchor: Date) -> Bool {
        guard self != .overall else { return false }
        let (_, end) = dateRange(anchor: anchor)
        return end <= Date()
    }
}

/// Week, month, year or the last 12 months, with a step back and forward.
struct StatsPeriodSelector: View {
    @Binding var period: StatsPeriod
    @Binding var anchor: Date

    var body: some View {
        VStack(spacing: AtlasDesign.Space.tight) {
            Picker("Period", selection: $period) { ForEach(StatsPeriod.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if period != .overall {
                HStack {
                    step("Earlier", "chevron.backward", isOn: true) { anchor = period.previous(from: anchor) }
                    Text(period.label(anchor: anchor)).font(.subheadline.monospacedDigit()).frame(maxWidth: .infinity)
                    step("Later", "chevron.forward", isOn: period.canGoForward(anchor: anchor)) { anchor = period.next(from: anchor) }
                }
            }
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
    }

    private func step(_ name: String, _ symbol: String, isOn: Bool, _ run: @escaping () -> Void) -> some View {
        Button(name, systemImage: symbol, action: run).labelStyle(TapIcon()).font(.body.weight(.medium))
            .buttonStyle(PressStyle()).disabled(!isOn).opacity(isOn ? 1 : 0.25)
    }
}
