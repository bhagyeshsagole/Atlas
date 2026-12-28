import SwiftUI

/// A month as a grid of days. Upper dots are workouts, lower dots are meals.
struct ActivityMonth: View {
    let month: Date
    let workouts: [Date: [ProgressWorkout]]
    let food: [Date: [FoodLog]]
    @Binding var chosen: Date?
    var isPicture = false

    var body: some View {
        let calendar = Calendar.current, grid = calendar.monthGrid(of: month), palette = Look.shared.palette
        VStack(spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(1..<8, id: \.self) { index in Text(calendar.veryShortStandaloneWeekdaySymbols[index % 7]).font(.caption).foregroundStyle(AtlasDesign.Ink.secondary).accessibilityHidden(true) }
                ForEach(0..<grid.blanks, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(grid.days, id: \.self) { day in cell(day, palette) }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            HStack(spacing: 16) {
                legend("Workouts", .training, palette)
                legend("Meals", .energy, palette)
                Spacer()
            }
            .font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
        }
    }

    private func cell(_ day: Date, _ palette: DotPalette) -> some View {
        let sessions = workouts[day]?.count ?? 0, meals = food[day]?.count ?? 0, isChosen = !isPicture && chosen == day, isAhead = day > .now, isToday = Calendar.current.isDateInToday(day)
        return Button {
            chosen = isChosen ? nil : day
            HapticPlayer.shared.play(.tick)
        } label: {
            VStack(spacing: 3) {
                DotPicture.Still(picture: .activity(workouts: sessions, meals: meals, palette: palette), use: DisplayUse.now(false)).aspectRatio(1.4, contentMode: .fit).opacity(isAhead ? 0.3 : 1).padding(.horizontal, 5)
                Text("\(Calendar.current.component(.day, from: day))").font(.caption.weight(isToday ? .semibold : .regular).monospacedDigit())
                    .foregroundStyle(isToday && !isPicture ? AtlasDesign.Ink.onPrimary : isAhead ? AtlasDesign.Ink.secondary.opacity(0.6) : AtlasDesign.Ink.primary)
                    .padding(.horizontal, 6).padding(.vertical, 1).background { if isToday, !isPicture { Capsule().fill(AtlasDesign.Ink.primary) } }
            }
            .padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 44)
            .background { if isChosen { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AtlasDesign.Ink.recessed) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).disabled(isAhead || isPicture)
        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
        .accessibilityValue(sessions + meals == 0 ? "Nothing logged" : [sessions > 0 ? TrendWords.count(sessions, "workout", "workouts") : nil, meals > 0 ? TrendWords.count(meals, "meal", "meals") : nil].compactMap(\.self).joined(separator: ", "))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func legend(_ name: String, _ role: DotRole, _ palette: DotPalette) -> some View {
        HStack(spacing: 6) {
            DotPicture.Still(picture: .grid(columns: 3, rows: 1, palette: palette) { _, _ in .init(role, lit: 1) }, use: DisplayUse.now(false)).frame(width: 26, height: 9)
            Text(name)
        }
        .accessibilityHidden(true)
    }
}

extension DotPicture {
    /// Up to four workouts in the two upper rows, up to four meals in the lower ones.
    static func activity(workouts: Int, meals: Int, palette: DotPalette) -> DotPicture {
        grid(columns: 4, rows: 3, palette: palette) { x, y in
            switch y {
            case 0: Cell(.training, lit: x < workouts ? 1 : 0, part: 1)
            case 1: nil
            default: Cell(.energy, lit: x < meals ? 1 : 0, part: 2)
            }
        }
    }
}

/// The month as a picture to send.
struct MonthPoster: View {
    let month: Date
    let workouts: [Date: [ProgressWorkout]]
    let food: [Date: [FoodLog]]

    var body: some View {
        let sessions = workouts.values.joined().count
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 2) {
                Text(month.formatted(.dateTime.month(.wide).year())).font(.title.weight(.light))
                Text("\(TrendWords.count(sessions, "workout", "workouts")) on \(TrendWords.count(workouts.values.count { !$0.isEmpty }, "day", "days"))").foregroundStyle(AtlasDesign.Ink.secondary)
            }
            ActivityMonth(month: month, workouts: workouts, food: food, chosen: .constant(nil), isPicture: true)
            Text("Atlas").font(AtlasDesign.TypeStyle.wordmark)
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .padding(28).frame(width: 390).background { AtlasRoom() }
        .environment(\.colorScheme, .light)
    }
}

/// Months with how active each was, to jump far back.
struct MonthPicker: View {
    let vm: ProgressViewModel
    @Binding var month: Date
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let calendar = Calendar.current, now = calendar.dateInterval(of: .month, for: .now)?.start ?? .now
        let days = Dictionary(grouping: Set(vm.workouts.map { calendar.startOfDay(for: $0.startedAt) })) { calendar.dateInterval(of: .month, for: $0)?.start ?? $0 }.mapValues(\.count)
        AtlasSheet("Pick a month", done: "Close") {
            LazyVStack(spacing: 0) {
                ForEach(0..<60, id: \.self) { back in
                    if let start = calendar.date(byAdding: .month, value: -back, to: now) {
                        let active = days[start]
                        Button {
                            month = start
                            dismiss()
                        } label: {
                            AtlasRow(start.formatted(.dateTime.month(.wide).year()), value: active.map { TrendWords.count($0, "active day", "active days") }) {
                                Image(systemName: "checkmark").opacity(start == month ? 1 : 0).accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(PressStyle()).accessibilityAddTraits(start == month ? .isSelected : [])
                    }
                }
            }
        }
    }
}
