import Foundation

/// What an athlete notes about a day. All of it is optional and private unless they share it.
enum JournalTag: String, Codable, CaseIterable, Identifiable, Sendable {
    case alcohol, lateCaffeine, lateMeal, stress, travel, sick, restDay, sauna, coldPlunge, creatine, hydrated, soreness
    var id: Self { self }
}

struct JournalEntry: Codable, Equatable, Sendable {
    let day: Date
    let tag: JournalTag
    /// 1 to 5 where the tag has a strength, such as soreness.
    var level: Int?
    var region: BodyRegion?
    var note: String?
}

/// What usually follows a tag. It describes the athlete's own days together and can't show a cause.
struct TagPattern: Equatable, Sendable {
    static let minimum = 5

    let tag: JournalTag
    let vital: Vital
    /// The average on mornings after the tag, minus the average on other mornings.
    let difference: Double
    let withTag: Int
    let without: Int
    /// False when the difference is as small as the usual variation.
    let isClear: Bool

    /// The morning after counts, because a tag describes the day before. Days outside `journaled` are unknown and not a "no".
    static func find(_ tag: JournalTag, in entries: [JournalEntry], journaled: Set<Date>, against vital: DailyVital,
                     calendar: Calendar = .current) -> ViewState<TagPattern> {
        let tagged = Set(entries.filter { $0.tag == tag }.map { calendar.startOfDay(for: $0.day) })
        var yes: [Double] = [], no: [Double] = []
        for morning in vital.days where !morning.isSubstitute {
            guard let before = calendar.date(byAdding: .day, value: -1, to: morning.day), journaled.contains(before) else { continue }
            if tagged.contains(before) { yes.append(morning.value) } else { no.append(morning.value) }
        }
        guard !yes.isEmpty || !no.isEmpty else { return .empty }
        guard yes.count >= minimum, no.count >= minimum else {
            return .insufficientData(daysCollected: min(yes.count, no.count), required: minimum)
        }
        let (difference, isClear) = Groups.compare(yes, no)
        return .ready(TagPattern(tag: tag, vital: vital.vital, difference: difference, withTag: yes.count, without: no.count, isClear: isClear))
    }
}
