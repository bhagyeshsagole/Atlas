import SwiftUI

// MARK: - StatsPeriod

enum StatsPeriod: String, CaseIterable, Equatable {
    case week    = "Week"
    case month   = "Month"
    case year    = "Year"
    case overall = "Overall"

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
            return (.distantPast, .distantFuture)
        }
    }

    func label(anchor: Date) -> String {
        var cal = Calendar.current; cal.firstWeekday = 2
        switch self {
        case .week:
            let (start, end) = dateRange(anchor: anchor)
            let lastDay = cal.date(byAdding: .day, value: -1, to: end) ?? end
            let fmt = DateFormatter(); fmt.dateFormat = "M/d"
            return "\(fmt.string(from: start)) to \(fmt.string(from: lastDay))"
        case .month:
            let fmt = DateFormatter(); fmt.dateFormat = "MMMM yyyy"
            return fmt.string(from: anchor)
        case .year:
            let fmt = DateFormatter(); fmt.dateFormat = "yyyy"
            return fmt.string(from: anchor)
        case .overall:
            return "All Time"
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

// MARK: - StatsPeriodSelector

/// Segmented pill + optional date navigation chevrons.
struct StatsPeriodSelector: View {

    @Binding var period: StatsPeriod
    @Binding var anchor: Date
    var tint: Color = Color(hex: "30D158")

    private let warmGray = Color(hex: "A39888")
    private let cream    = Color(hex: "F5F0E8")

    var body: some View {
        VStack(spacing: 8) {
            pillRow
            if period != .overall { chevronRow }
        }
    }

    // MARK: Pill row

    private var pillRow: some View {
        HStack(spacing: 0) {
            ForEach(StatsPeriod.allCases, id: \.self) { p in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { period = p }
                } label: {
                    Text(p.rawValue)
                        .font(.system(size: 13, weight: period == p ? .semibold : .medium))
                        .foregroundStyle(period == p ? .black : warmGray)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background {
                            if period == p {
                                Capsule().fill(tint)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.07), in: Capsule())
    }

    // MARK: Chevron row

    private var chevronRow: some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    anchor = period.previous(from: anchor)
                }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(warmGray)
                    .frame(width: 36, height: 28)
            }
            .buttonStyle(.plain)

            Text(period.label(anchor: anchor))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(cream)
                .frame(maxWidth: .infinity)
                .animation(nil, value: anchor)

            Button {
                guard period.canGoForward(anchor: anchor) else { return }
                withAnimation(.easeInOut(duration: 0.15)) {
                    anchor = period.next(from: anchor)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(period.canGoForward(anchor: anchor) ? warmGray : warmGray.opacity(0.2))
                    .frame(width: 36, height: 28)
            }
            .buttonStyle(.plain)
            .disabled(!period.canGoForward(anchor: anchor))
        }
    }
}
