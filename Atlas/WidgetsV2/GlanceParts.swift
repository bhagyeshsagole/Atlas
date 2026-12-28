import SwiftUI
import WidgetKit

enum GlanceLink {
    static func url(_ text: String) -> URL { URL(string: "atlas://\(text)") ?? URL(filePath: "/") }
    static func workout(_ id: UUID) -> URL { url("history/workout?id=\(id.uuidString.lowercased())") }
    static func template(_ id: UUID) -> URL { url("workout/start-template?id=\(id.uuidString.lowercased())") }
}

enum GlanceWords {
    static func hours(_ hours: Double) -> String { minutes(Int((hours * 60).rounded())) }
    static func minutes(_ minutes: Int) -> String { minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h " + (minutes % 60 < 10 ? "0" : "") + "\(minutes % 60)" }
    static func grams(_ value: Double) -> String { "\(Int(value.rounded()))" }
    static func count(_ value: Int, _ one: String, _ many: String) -> String { "\(value) \(value == 1 ? one : many)" }
    /// A clock time never gets old while the widget waits for new data.
    static func moment(_ date: Date, now: Date) -> String { Calendar.current.isDate(date, inSameDayAs: now) ? date.formatted(date: .omitted, time: .shortened) : day(date, now: now) }
    static func day(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
    static func weight(_ pounds: Double?, kilograms: Bool) -> String {
        guard let pounds, pounds > 0 else { return "Body weight" }
        let value = kilograms ? pounds * 0.45359237 : pounds
        return "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(kilograms ? "kg" : "lb")"
    }
}

enum GlanceSport {
    static func symbol(_ type: String?) -> String {
        switch type {
        case "lift": "dumbbell"
        case "run": "figure.run"
        case "swim": "figure.pool.swim"
        case "cycle": "figure.outdoor.cycle"
        case "climb": "figure.climbing"
        case "stretch": "figure.flexibility"
        case "yoga": "figure.mind.and.body"
        case "hike": "figure.hiking"
        case "walk": "figure.walk"
        default: "figure.mixed.cardio"
        }
    }
    static func name(_ type: String) -> String {
        switch type {
        case "lift": "Lift"
        case "run": "Run"
        case "swim": "Swim"
        case "cycle": "Ride"
        case "climb": "Climb"
        case "stretch": "Stretch"
        case "yoga": "Yoga"
        case "hike": "Hike"
        case "walk": "Walk"
        default: "Workout"
        }
    }
}

/// A number with its name.
struct GlanceFigure: View {
    let label: String
    let value: String?
    var unit: String?
    var isLarge = false
    /// Four beside each other in half a widget.
    var isSmall = false
    @Environment(\.glance) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let value {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(value).font((isLarge ? Font.title2 : isSmall ? .callout : .title3).weight(isSmall ? .regular : .light).monospacedDigit())
                    if let unit { Text(unit).font(.caption2).foregroundStyle(style.soft) }
                }
            } else {
                Text("No data").font(.caption).foregroundStyle(style.soft).frame(minHeight: isLarge ? 28 : 24, alignment: .bottomLeading)
            }
            Text(label).font(.caption2).foregroundStyle(style.soft)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A small pentagon with a sign, like the ones in the app.
struct GlanceBadge: View {
    let role: DotRole
    let symbol: String
    var size: CGFloat = 28
    @Environment(\.glance) private var style

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.4, weight: .medium))
            .foregroundStyle(style.onArea)
            .offset(y: size * 0.03)
            .frame(width: size, height: size)
            .background { PentagonShape().fill(style.area(role)) }
            .widgetAccentable()
            .accessibilityHidden(true)
    }
}

/// One line that opens something.
struct GlanceRow: View {
    let role: DotRole
    let symbol: String
    let title: String
    var detail: String?
    var value: String?
    var badge: CGFloat = 28
    @Environment(\.glance) private var style

    var body: some View {
        HStack(spacing: 9) {
            GlanceBadge(role: role, symbol: symbol, size: badge)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.subheadline.weight(.medium))
                if let detail { Text(detail).font(.caption2).foregroundStyle(style.soft) }
            }
            Spacer(minLength: 4)
            if let value { Text(value).font(.caption.monospacedDigit()).foregroundStyle(style.soft).layoutPriority(-1) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct GlanceRule: View {
    @Environment(\.glance) private var style
    var body: some View { style.rule.frame(height: 0.5) }
}

/// A day as a small pentagon. Its form carries the meaning, so it reads the same without color.
struct GlanceDay: View {
    enum Form {
        /// It happened, or everything was in range.
        case full
        /// Some of it was in range.
        case part
        /// It was logged and out of range.
        case out
        case open, ahead
    }

    let form: Form
    let role: DotRole
    var symbol: String?
    var number: Int?
    var isToday = false
    var size: CGFloat = 26
    @Environment(\.glance) private var style

    var body: some View {
        ZStack {
            switch form {
            case .full: PentagonShape().fill(style.area(role))
            case .part:
                PentagonShape().fill(style.empty)
                // A little larger where the number on it is dark and its surroundings are too.
                PentagonShape().fill(style.area(role)).padding(size * (style.onArea == style.ink ? 0.2 : 0.13))
            case .out: PentagonShape(inset: 1).stroke(style.words(role), lineWidth: 2)
            case .open: PentagonShape().fill(style.empty)
            case .ahead: PentagonShape().fill(style.empty.opacity(0.5))
            }
            Group {
                if let symbol { Image(systemName: symbol).font(.system(size: size * 0.4, weight: .medium)) }
                else if let number { Text("\(number)").font(.system(size: size * 0.4, weight: isToday ? .bold : .regular).monospacedDigit()) }
            }
            .foregroundStyle(form == .ahead ? style.soft : form == .full || form == .part ? style.onArea : style.ink)
            .offset(y: size * 0.04)
        }
        .frame(width: size, height: size)
        // A small dot under it is today.
        .overlay(alignment: .bottom) { if isToday { Circle().fill(style.ink).frame(width: 4, height: 4).offset(y: 5) } }
        .widgetAccentable(form == .full)
    }
}

extension GlanceDay.Form {
    /// The status that the app saves for a day of food.
    init(food status: String?) {
        self = switch status { case "green": .full; case "yellow": .part; case "red": .out; default: .open }
    }

    var food: String {
        switch self { case .full: "energy and protein in range"; case .part: "one of energy and protein in range"; case .out: "out of range"; case .open, .ahead: "nothing decided yet" }
    }
}

/// Monday to Sunday, one pentagon for each day.
struct GlanceWeek: View {
    enum Kind { case training, food }
    let kind: Kind
    let days: [DaySummary]
    let now: Date
    var size: CGFloat = 26
    var showsLetters = true
    var isLinked = true
    @Environment(\.glance) private var style

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days.suffix(7)) { day in
                if isLinked { Link(destination: destination(day)) { mark(day) } } else { mark(day) }
            }
        }
    }

    private func destination(_ day: DaySummary) -> URL {
        kind == .food ? GlanceLink.url("nutrition") : GlanceLink.url(day.lastWorkoutType.map { "history?type=\($0)" } ?? "history")
    }

    private func mark(_ day: DaySummary) -> some View {
        let isAhead = day.date > now, isToday = Calendar.current.isDate(day.date, inSameDayAs: now)
        let form: GlanceDay.Form = isAhead ? .ahead : kind == .food ? .init(food: day.nutritionStatus) : day.workoutTypes.isEmpty ? .open : .full
        return VStack(spacing: 4) {
            if showsLetters { Text(day.date, format: .dateTime.weekday(.narrow)).font(.caption2.weight(isToday ? .bold : .regular)).foregroundStyle(isToday ? style.ink : style.soft) }
            GlanceDay(form: form, role: kind == .food ? .energy : .training, symbol: kind == .training && size >= 20 ? day.lastWorkoutType.map(GlanceSport.symbol) : nil, isToday: isToday, size: size)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(day.date, format: .dateTime.weekday(.wide)))
        .accessibilityValue(kind == .food ? form.food : day.workoutTypes.isEmpty ? "No workout" : day.workoutTypes.map(GlanceSport.name).joined(separator: ", "))
    }
}

/// The current month, one pentagon for each day.
struct GlanceMonth: View {
    let role: DotRole
    let now: Date
    /// For a month of five weeks. One with six gets a little less.
    var size: CGFloat = 26
    let form: (Date) -> GlanceDay.Form
    var symbol: (Date) -> String? = { _ in nil }
    let spoken: (Date) -> String
    @Environment(\.glance) private var style

    private var calendar: Calendar { .current }
    private var dates: [Date] {
        guard let month = calendar.dateInterval(of: .month, for: now), let count = calendar.range(of: .day, in: .month, for: now)?.count else { return [] }
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: month.start) }
    }
    /// Weeks start on Monday everywhere in Atlas.
    private var weeks: [[Date?]] {
        let blanks = ((dates.first.map { calendar.component(.weekday, from: $0) } ?? 2) + 5) % 7
        let cells = [Date?](repeating: nil, count: blanks) + dates.map(Optional.some)
        return stride(from: 0, to: cells.count, by: 7).map { start in (start..<start + 7).map { cells.indices.contains($0) ? cells[$0] : nil } }
    }

    var body: some View {
        let weeks = weeks, size = weeks.count > 5 ? size - 5 : size
        return Grid(horizontalSpacing: 0, verticalSpacing: 6) {
            GridRow {
                ForEach(Array(weekdays.enumerated()), id: \.offset) { _, letter in Text(letter).font(.caption2).foregroundStyle(style.soft).frame(maxWidth: .infinity) }
            }
            .accessibilityHidden(true)
            ForEach(weeks.indices, id: \.self) { week in
                GridRow {
                    ForEach(weeks[week].indices, id: \.self) { index in
                        if let date = weeks[week][index] {
                            let isAhead = date > now, isToday = calendar.isDate(date, inSameDayAs: now)
                            GlanceDay(form: isAhead ? .ahead : form(date), role: role, symbol: isAhead ? nil : symbol(date), number: calendar.component(.day, from: date), isToday: isToday, size: size)
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(date, format: .dateTime.day().month(.wide)))
                                .accessibilityValue(isAhead ? "Not here yet" : spoken(date))
                        } else {
                            Color.clear.frame(height: size)
                        }
                    }
                }
            }
        }
    }

    private var weekdays: [String] {
        let letters = calendar.veryShortStandaloneWeekdaySymbols
        return Array(letters[1...] + letters[..<1])
    }
}

/// Shown until the app has saved something for this account.
struct GlanceSignedOut: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GlanceRing(size: 22)
            Text("Open Atlas to load your day.").font(.subheadline)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(16)
    }
}
