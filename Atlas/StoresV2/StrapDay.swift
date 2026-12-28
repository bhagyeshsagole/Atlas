import Foundation

/// A day as WHOOP tells it, with WHOOP's own scores. Atlas shows them under that name and never mixes them into its own.
struct StrapDay: Equatable, Identifiable, Sendable {
    enum Stage: CaseIterable, Sendable { case deep, rem, light, awake }

    let day: Date
    let row: Tables.WearableDayRow
    var id: Date { day }

    /// The minutes of each stage. Empty when WHOOP didn't share them. WHOOP gives totals and not the course of the night.
    var stages: [(stage: Stage, minutes: Double)] {
        [(Stage.deep, row.deepMinutes), (.rem, row.remMinutes), (.light, row.lightMinutes), (.awake, row.awakeMinutes)].compactMap { stage, minutes in minutes.map { (stage, $0) } }
    }

    /// From falling asleep to waking up.
    var span: DateInterval? { row.asleepFrom.flatMap { from in row.awakeAt.flatMap { from < $0 ? DateInterval(start: from, end: $0) : nil } } }
}

extension Tables.WearableWorkoutRow {
    /// Minutes in WHOOP's heart rate zones 0 to 5. Nil when it didn't share all of them.
    var zones: [Double]? { zoneMinutes.flatMap { $0.count == 6 && $0.contains { $0 > 0 } ? $0 : nil } }
}
