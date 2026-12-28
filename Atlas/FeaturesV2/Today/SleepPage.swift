import SwiftUI

/// The last 14 nights against what you need, and tonight's bedtime.
struct SleepPage: View {
    let stores: AthleteStores
    var now = Date()
    @State private var choosingWake = false
    @State private var chosen: Int?
    @State private var showsNights = false
    private var recovery: RecoveryStore { stores.recovery }
    private var days: [Date] {
        let cal = Calendar.current
        return (1 - SleepBalance.window...0).compactMap { cal.date(byAdding: .day, value: $0, to: cal.startOfDay(for: now)) }
    }

    private func reading(_ date: Date) -> DailyVital.Day? { recovery.vitals[.sleepHours]?.days.first { Calendar.current.isDate($0.day, inSameDayAs: date) } }

    var body: some View {
        AtlasPage {
            AthleteState(state: recovery.sleep, name: "sleep balance", retry: { await recovery.load() }) { balance in
                VStack(alignment: .leading, spacing: 16) {
                    chart
                    VStack(alignment: .leading, spacing: 4) {
                        Figure(value: balance.debtHours > 0 ? Vital.sleepHours.amount(balance.debtHours) : "On target", note: balance.debtHours > 0 ? "short in 14 nights" : nil)
                        Text(sentence(balance)).font(.title3)
                    }
                }
            } empty: { ConnectReadings(recovery: recovery) }
            if stores.sharing.scope.canEdit { plan }
            AtlasSection("Nights") {
                VStack(spacing: 0) {
                    ForEach(showsNights ? days.reversed() : Array(days.reversed().prefix(4)), id: \.self) { day in
                        let row = AtlasRow(day.formatted(.dateTime.weekday(.wide).day().month()), detail: detail(day), value: reading(day).map { Vital.sleepHours.amount($0.value) } ?? "Missing", opens: opens(day))
                        if opens(day) { NavigationLink { StrapDayPage(stores: stores, day: day) } label: { row }.buttonStyle(PressStyle()) } else { row }
                    }
                }
            } more: { Button(showsNights ? "Fewer" : "All 14") { withAnimation(.smooth(duration: 0.2)) { showsNights.toggle() } } }
        }
        .navigationTitle("Sleep and bedtime").navigationBarTitleDisplayMode(.inline)
    }

    /// A night that WHOOP told in stages has a page of its own.
    private func opens(_ day: Date) -> Bool { stores.sharing.scope.canEdit && recovery.strapDays.contains { Calendar.current.isDate($0.day, inSameDayAs: day) && !$0.stages.isEmpty } }

    private func sentence(_ balance: SleepBalance) -> String {
        let nights = balance.missingNights == 0 ? "All 14 nights measured." : "\(balance.nights) nights measured, \(balance.missingNights) missing."
        return nights + (balance.bedtimeSpread.map { " Your bedtime varies by \($0) minutes." } ?? "")
    }

    private func detail(_ day: Date) -> String? {
        guard let sample = reading(day) else { return nil }
        let night = recovery.nights.first { Calendar.current.isDate($0.day, inSameDayAs: day) }.flatMap { $0.asleep.duration > 0 ? $0.asleep : nil }
        return [night.map { "\(Words.time($0.start)) to \(Words.time($0.end))" }, sample.source.deviceName].compactMap(\.self).joined(separator: ", ")
    }

    private var chart: some View {
        DotChart(bars: days.map { day in
            let hours = reading(day)?.value
            return .init(hours, name: day.formatted(.dateTime.weekday().day().month()), text: hours.map { Vital.sleepHours.amount($0) } ?? "")
        }, role: .energy, usual: 0...recovery.sleepNeed, name: "Sleep in the last 14 nights", chosen: $chosen)
    }

    private var plan: some View {
        AtlasPanel {
            VStack(alignment: .leading, spacing: 12) {
                if let bedtime = stores.today.bedtime {
                    Text("Bedtime tonight").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
                    Figure(value: Words.time(bedtime), isSmall: true)
                } else {
                    Text("Set a wake time and record at least five nights for a bedtime suggestion.").foregroundStyle(AtlasDesign.Ink.secondary)
                }
                Stepper("Sleep you need: \(Vital.sleepHours.amount(recovery.sleepNeed))", value: Bindable(recovery).sleepNeed, in: 1...16, step: 0.25)
                if stores.today.wakeMinutes == nil && !choosingWake {
                    Button("Set a wake time") { choosingWake = true }.buttonStyle(ChipStyle())
                } else {
                    DatePicker("Wake time", selection: wake, displayedComponents: .hourAndMinute)
                    if stores.today.wakeMinutes != nil { Button("Remove wake time") { choosingWake = false; stores.today.wakeMinutes = nil }.buttonStyle(ChipStyle()) }
                }
            }
        }
    }

    private var wake: Binding<Date> {
        Binding(get: {
            guard let mins = stores.today.wakeMinutes else { return now }
            return Calendar.current.date(bySettingHour: mins / 60, minute: mins % 60, second: 0, of: now) ?? now
        }, set: { value in
            let cal = Calendar.current
            let mins = cal.component(.hour, from: value) * 60 + cal.component(.minute, from: value)
            if stores.today.wakeMinutes.map({ $0 / 15 }) != mins / 15 { HapticPlayer.shared.play(.tick) }
            stores.today.wakeMinutes = mins
        })
    }
}

extension AthleteMode.Kind {
    var title: String {
        switch self {
        case .sick: "Sick"
        case .travel: "Travel"
        case .vacation: "Vacation"
        case .injury(let region): "Injury to \(region.rawValue.athleteTitle.lowercased())"
        }
    }
    var changes: String {
        switch self {
        case .sick: "Atlas pauses your score and leaves sick days out of your usual range."
        case .travel: "Travel days stay out of your usual range."
        case .vacation: "Atlas adjusts suggestions for limited equipment."
        case .injury(let region): "Atlas adjusts suggestions that involve your \(region.rawValue.athleteTitle.lowercased())."
        }
    }
}

/// Sick, travel, vacation and injury. A mode pauses the streak and changes what Atlas suggests.
struct TrainingModes: View {
    let recovery: RecoveryStore

    var body: some View {
        AtlasPage {
            VStack(alignment: .leading, spacing: 8) {
                Text(recovery.activeModes.isEmpty ? "No mode is on." : "\(recovery.activeModes.map(\.kind.title).joined(separator: " and ")) \(recovery.activeModes.count == 1 ? "mode is" : "are") on.").font(.title3)
                Text("Every mode pauses your weekly streak. When it ends, its dates stay in your history." + (recovery.streak > 0 ? " You are at \(recovery.streak) \(recovery.streak == 1 ? "week" : "weeks") in a row." : "")).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            ForEach(recovery.activeModes) { mode in
                AtlasPanel {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(mode.kind.title).font(.headline)
                            Text("Since \(mode.start.formatted(.dateTime.day().month(.wide))). \(mode.kind.changes)").foregroundStyle(AtlasDesign.Ink.secondary)
                        }
                        if mode.end == nil {
                            Button("End this mode") {
                                recovery.end(mode)
                                HapticPlayer.shared.play(.confirm)
                            }
                            .buttonStyle(ChipStyle())
                        } else { Text("Ends today. Tomorrow everything is back to normal.") }
                    }
                }
            }
            AtlasSection("Turn on") {
                VStack(spacing: 0) {
                    start(.sick, "cross.case")
                    start(.travel, "airplane")
                    start(.vacation, "sun.max")
                    Menu { ForEach(BodyRegion.allCases) { region in Button(region.rawValue.athleteTitle) { begin(.injury(region)) } } } label: {
                        AtlasRow("Injury", detail: "Choose the part of your body", opens: true) { PartBadge(role: .breathing, symbol: "bandage", isOn: false, size: 40) }
                    }
                }
                .buttonStyle(PressStyle())
            }
            let past = recovery.modes.filter { $0.end != nil }.sorted { $0.start > $1.start }
            if !past.isEmpty {
                AtlasSection("Earlier") { VStack(spacing: 0) { ForEach(past) { mode in if let end = mode.end, end > mode.start { AtlasRow(mode.kind.title, detail: (mode.start..<end).formatted(.interval.day().month().year())) } } } }
            }
        }
        .navigationTitle("Training modes").navigationBarTitleDisplayMode(.inline)
    }

    private func start(_ kind: AthleteMode.Kind, _ symbol: String) -> some View {
        let isOn = recovery.activeModes.contains { $0.kind == kind }
        return Button { begin(kind) } label: { AtlasRow(kind.title, detail: kind.changes) { PartBadge(role: .breathing, symbol: symbol, isOn: isOn, size: 40) } }.disabled(isOn)
    }

    private func begin(_ kind: AthleteMode.Kind) {
        recovery.start(kind)
        HapticPlayer.shared.play(.confirm)
    }
}
