import Foundation

/// A page to print or to send: the card for a workout or the list for a race.
struct PrintSheet: Equatable, Sendable {
    struct Row: Equatable, Sendable {
        let text: String
        var detail: String?
        /// Empty boxes to tick by hand, one for each set or thing to pack.
        var boxes = 1
        var isDone = false
    }

    struct Section: Equatable, Sendable {
        let title: String
        let rows: [Row]
    }

    let title: String
    var subtitle: String?
    let sections: [Section]
    var isEmpty: Bool { sections.allSatisfy(\.rows.isEmpty) }

    /// The same content as plain text, for a message.
    var text: String {
        let parts = sections.filter { !$0.rows.isEmpty }.map { section in
            ([section.title] + section.rows.map { row in
                let boxes = Array(repeating: row.isDone ? "[x]" : "[ ]", count: max(0, row.boxes)).joined()
                return [boxes, row.text, row.detail.map { "(\($0))" }].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " ")
            }).joined(separator: "\n")
        }
        return ([[title, subtitle].compactMap(\.self).joined(separator: "\n")] + parts).joined(separator: "\n\n")
    }

    /// The two stages stay apart, so nobody ticks off the morning the night before.
    static func packing(_ list: RaceChecklist, race: RaceEvent, day: String) -> PrintSheet {
        func rows(_ stage: RaceChecklist.Stage) -> [Row] { list.list(stage).map { Row(text: $0.title, isDone: $0.doneAt != nil) } }
        return PrintSheet(title: race.name, subtitle: [day, race.place, race.bib.map { "Bib \($0)" }].compactMap(\.self).joined(separator: ", "),
                          sections: [Section(title: "Night before", rows: rows(.nightBefore)), Section(title: "Race morning", rows: rows(.raceMorning))])
    }
}
