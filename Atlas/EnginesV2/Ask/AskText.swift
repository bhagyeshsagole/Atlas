import Foundation
import NaturalLanguage

/// Turns the assistant's text into pieces, and refuses every number that no tool returned.
struct AskText: Sendable {
    enum Fault: Error, Equatable, Sendable { case ownNumber(String), unknownReference(String), empty }

    let facts: [String: AskFact]
    /// Text the assistant may repeat: the question, and names such as "Zone 2 run".
    let known: [String]
    /// The days that the tools looked at.
    let days: [DateInterval]
    var calendar = Calendar.current

    private static var reference: Regex<(Substring, Substring)> { #/\{([^{}]*)\}/# }
    private static var digits: Regex<Substring> { #/\d+(?:[.,:]\d+)*/# }
    /// "One" and "two" are in too many plain sentences. The rest would hide an invented number in a word.
    private static let numberWords: Set<String> = ["three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
                                                   "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand", "dozen",
                                                   "twice", "double", "doubled", "triple", "tripled", "halved", "tenfold", "twofold", "threefold"]

    func read(_ text: String) -> Result<[AskAnswer.Piece], Fault> {
        let text = text.replacing(#/[*_`]+/#, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failure(.empty) }
        let spelled = SpelledNumbers(in: text)
        var pieces: [AskAnswer.Piece] = [], rest = text[...]
        while let match = rest.firstMatch(of: Self.reference) {
            if let fault = add(rest[..<match.range.lowerBound], spelled, to: &pieces) { return .failure(fault) }
            let name = match.1.trimmingCharacters(in: .whitespaces)
            if let fact = facts[name] { pieces.append(.fact(fact)) }
            else if let day = day(name) { pieces.append(.day(day)) }
            else { return .failure(.unknownReference(name)) }
            rest = rest[match.range.upperBound...]
        }
        if let fault = add(rest, spelled, to: &pieces) { return .failure(fault) }
        return .success(pieces)
    }

    private func add(_ text: Substring, _ spelled: SpelledNumbers, to pieces: inout [AskAnswer.Piece]) -> Fault? {
        guard !text.isEmpty else { return nil }
        for match in text.matches(of: Self.digits) where !isKnown(String(match.output)) { return .ownNumber(String(match.output)) }
        for word in text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init) where (Self.numberWords.contains(word) || spelled.contains(word)) && !isKnown(word) { return .ownNumber(word) }
        pieces.append(.text(String(text)))
        return nil
    }

    /// The whole number has to be in a known text. The 5 of "50" isn't enough.
    private func isKnown(_ number: String) -> Bool {
        known.contains { text in
            text.lowercased().split { !($0.isLetter || $0.isNumber || ".,:".contains($0)) }.contains { word in
                let word = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,:"))
                return word == number || word.matches(of: Self.digits).contains { String($0.output) == number }
            }
        }
    }

    private func day(_ name: String) -> Date? {
        guard name.wholeMatch(of: #/\d{4}-\d{2}-\d{2}/#) != nil, let day = DayStamp(text: name)?.date(calendar: calendar) else { return nil }
        return days.contains { $0.start <= day && day <= $0.end } ? day : nil
    }
}

/// Number words from three up, in the language of a text. Characters such as the Chinese ones for numbers aren't found.
private struct SpelledNumbers {
    private let formatter = NumberFormatter()
    /// German and others write a number as one word, and the formatter can't read those.
    private let compounds: Set<String>

    init(in text: String) {
        let formatter = formatter
        formatter.numberStyle = .spellOut
        formatter.locale = Locale(identifier: NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue ?? "en")
        compounds = Set((Array(3...999) + (10...99).map { $0 * 100 }).compactMap { number in
            let word = formatter.string(from: number as NSNumber)?.replacingOccurrences(of: "\u{AD}", with: "").lowercased()
            return word.flatMap { $0.allSatisfy(\.isLetter) ? $0 : nil }
        })
    }

    func contains(_ word: String) -> Bool { compounds.contains(word) || (formatter.number(from: word)?.doubleValue ?? 0) > 2 }
}

extension DayStamp {
    /// Nil unless it is a real day, so "2026-02-30" can't become a day in March.
    init?(text: String) {
        guard let day = try? JSONDecoder().decode(DayStamp.self, from: Data("\"\(text)\"".utf8)) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let date = day.date(calendar: calendar), DayStamp(date, calendar: calendar) == day else { return nil }
        self = day
    }
}
