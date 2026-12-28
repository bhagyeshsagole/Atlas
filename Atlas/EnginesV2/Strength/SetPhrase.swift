import Foundation

/// Reads a spoken or typed set, such as "185 for 6 at RPE 8" or "3x5 at 100 kg". The result is a draft to confirm.
struct SetPhrase: Equatable, Sendable {
    var sets = 1
    var reps: Int
    /// Nil for body weight.
    var weight: Double?
    var unit: MassUnit
    var rir: Double?

    init?(_ text: String, defaultUnit: MassUnit) {
        var rest = " " + text.lowercased().replacing(",", with: ".") + " "
        /// Takes the first match out of the text, so its numbers aren't read twice.
        func take(_ pattern: String) -> [String]? {
            guard let expression = try? NSRegularExpression(pattern: pattern),
                  let match = expression.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                  let whole = Range(match.range, in: rest) else { return nil }
            let groups = (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: rest).map { String(rest[$0]) } ?? "" }
            rest.replaceSubrange(whole, with: " ; ")
            return groups
        }
        let number = #"(\d+(?:\.\d+)?)"#
        if let rpe = take(#"(?:at\s+)?(?:an?\s+)?rpe\s*(?:of\s*)?"# + number) ?? take("@\\s*(10|[5-9](?:\\.5)?)(?=\\s)"), let value = Double(rpe[0]) {
            guard let spare = StrengthSet.rir(rpe: value) else { return nil }
            rir = spare
        } else if let spare = take(#"\brir\s*(?:of\s*)?(\d+)"#) ?? take(#"(\d+)\s*(?:reps?\s+)?(?:rir|in reserve|in the tank|left)"#) {
            rir = Double(spare[0])
        }
        unit = defaultUnit
        if let weighed = take(number + #"\s*(kilograms|kilogram|kilos|kilo|kgs|kg|pounds|pound|lbs|lb)\b"#) {
            weight = Double(weighed[0])
            unit = weighed[1].hasPrefix("k") ? .kg : .lb
        }
        let isBodyweight = take(#"\b(body\s?weight|bw)\b"#) != nil
        if weight == nil, !isBodyweight, let pair = take(number + #"\s*(?:for|x|×|by|times)\s*(\d+)\s*(?:reps?)?\s*(?:x|×|for)?\s*(\d+)?\s*(?:sets?)?"#) {
            let first = Double(pair[0]) ?? 0
            // "3x5 at 100" has the weight at the end. "100x5" has it at the start.
            if first <= 10, first == first.rounded(), let tail = take(#"(?:at|with|@)\s*"# + number) {
                sets = Int(first)
                weight = Double(tail[0])
            } else {
                weight = first
                sets = Int(pair[2]) ?? 1
            }
            reps = Int(pair[1]) ?? 0
        } else if let pair = take(#"(\d+)\s*(?:sets?\s*(?:of)?|x|×)\s*(\d+)"#) {
            sets = Int(pair[0]) ?? 1
            reps = Int(pair[1]) ?? 0
        } else if let count = take(#"(?:for\s*|x\s*)?(\d+)\s*(?:reps?|times)?"#) {
            reps = Int(count[0]) ?? 0
        } else {
            return nil
        }
        // Two numbers without a word between them, or a number left over, is a guess Atlas shouldn't make.
        guard rest.range(of: #"\d"#, options: .regularExpression) == nil, (1...100).contains(reps), (1...20).contains(sets),
              isBodyweight || weight != nil, weight.map({ $0 > 0 && $0 <= 2_000 }) ?? true else { return nil }
    }
}

/// Seconds for lowering, the bottom, lifting and the top, such as 3-1-1-0.
struct Tempo: Codable, Equatable, Sendable {
    let lower: Int, bottom: Int, lift: Int, top: Int

    init?(_ text: String) {
        let parts = text.split(whereSeparator: { "- /".contains($0) }).map(String.init)
        // X means as fast as possible.
        let numbers = parts.compactMap { $0.lowercased() == "x" ? 0 : Int($0) }
        guard parts.count == 4, numbers.count == 4, numbers.allSatisfy({ (0...20).contains($0) }) else { return nil }
        (lower, bottom, lift, top) = (numbers[0], numbers[1], numbers[2], numbers[3])
    }

    var secondsPerRep: Int { lower + bottom + max(lift, 1) + top }
}

/// Shortens a session to the time there is. The template stays as it was.
enum SessionCompressor {
    struct Item: Equatable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let isCompound: Bool
        var sets: Int
        /// Rest between sets, in seconds.
        var rest: Int
        /// The athlete marked it as one to keep.
        var isKey = false
        var minutes: Double { Double(sets) * (40 + Double(rest)) / 60 + 1 }
    }

    struct Result: Equatable, Sendable {
        let kept: [Item]
        let dropped: [Item]
        let minutes: Double
    }

    /// Key and compound movements come first and keep at least two sets. Order stays as planned.
    static func fit(_ items: [Item], into minutes: Double) -> Result {
        var kept: [Item] = [], left = max(0, minutes)
        let order = items.enumerated().sorted { a, b in
            (a.element.isKey ? 0 : a.element.isCompound ? 1 : 2, a.offset) < (b.element.isKey ? 0 : b.element.isCompound ? 1 : 2, b.offset)
        }
        for (_, item) in order {
            var item = item
            while item.minutes > left, item.sets > 2 { item.sets -= 1 }
            guard item.minutes <= left else { continue }
            kept.append(item)
            left -= item.minutes
        }
        let ids = Set(kept.map(\.id))
        return Result(kept: items.compactMap { item in kept.first { $0.id == item.id } }, dropped: items.filter { !ids.contains($0.id) },
                      minutes: kept.map(\.minutes).reduce(0, +))
    }
}
