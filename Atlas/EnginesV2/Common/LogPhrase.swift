import Foundation

/// Turns one line, such as "ran 5k in 24:30" or "coffee 200 mg", into a draft. The athlete confirms it before anything is saved.
enum LogDraft: Equatable, Sendable {
    case run(meters: Double, seconds: Double?)
    case swim(meters: Double, seconds: Double?)
    case climbs(grade: String, scale: GradeScale, count: Int, outcome: ClimbOutcome)
    case intake(IntakeEntry.Kind, amount: Double, name: String?)
    case weight(kg: Double)
    case set(SetPhrase)
    /// Food needs an estimate, so the text goes to the meal form.
    case meal(String)

    /// Nil when a rule doesn't fit exactly. Atlas asks instead of guessing.
    init?(_ text: String, unit: MassUnit, usesMiles: Bool, now: Date = .now) {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, line.count <= 300 else { return nil }
        let lower = line.lowercased()
        func groups(_ pattern: String) -> [String]? {
            guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
                  let match = expression.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) else { return nil }
            return (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: line).map { String(line[$0]) } ?? "" }
        }
        func number(_ text: String) -> Double? { Double(text.replacing(",", with: ".")) }
        /// "24:30", "1:45:10", "45 min" or "1h 20m".
        func duration() -> Double? {
            if let clock = groups(#"(?:in|at|for)?\s*\b(\d{1,2}):(\d{2})(?::(\d{2}))?\b"#) {
                let parts = clock.compactMap(Double.init)
                return parts.count == 3 ? parts[0] * 3_600 + parts[1] * 60 + parts[2] : parts[0] * 60 + parts[1]
            }
            let hours = groups(#"(\d+(?:[.,]\d+)?)\s*(?:h|hr|hrs|hours?)\b"#).flatMap { number($0[0]) } ?? 0
            let minutes = groups(#"(\d+(?:[.,]\d+)?)\s*(?:m|min|mins|minutes?)\b"#).flatMap { number($0[0]) } ?? 0
            let total = hours * 3_600 + minutes * 60
            return total > 0 ? total : nil
        }
        func has(_ words: String) -> Bool { lower.range(of: "\\b(?:\(words))\\b", options: .regularExpression) != nil }

        if has("ran|run|running|jog|jogged") {
            let meters: Double? = if has("half marathon") { 21_097.5 } else if has("marathon") { 42_195 }
                else if let pair = groups(#"(\d+(?:[.,]\d+)?)\s*(km|k|kilometers?|mi|miles?)\b"#), let value = number(pair[0]) {
                    pair[1].lowercased().hasPrefix("k") ? value * 1_000 : Units.km(miles: value) * 1_000
                } else if let bare = groups(#"\b(?:ran|run|jogged)\s+(\d+(?:[.,]\d+)?)(?![\d:]|\s*(?:m|min|h|hr|hours?|minutes?)\b)"#), let value = number(bare[0]) {
                    usesMiles ? Units.km(miles: value) * 1_000 : value * 1_000
                } else { nil }
            guard let meters, meters > 0, meters <= 500_000 else { return nil }
            self = .run(meters: meters, seconds: duration())
        } else if has("swam|swim|swimming") {
            guard let pair = groups(#"(\d+(?:[.,]\d+)?)\s*(km|meters?|m|yards?|yds?)\b"#), let value = number(pair[0]) else { return nil }
            let kind = pair[1].lowercased()
            let meters = kind == "km" ? value * 1_000 : kind.hasPrefix("y") ? Units.meters(yards: value) : value
            guard meters > 0, meters <= 50_000 else { return nil }
            self = .swim(meters: meters, seconds: duration())
        } else if let climb = groups(#"\b(?:(\d{1,2})\s*x?\s+)?(v\d{1,2}|5\.\d{1,2}[a-d]?)s?\b"#), has("climbed|sent|send|flashed|flash|onsighted|onsight|tried|worked|projected|did") {
            let grade = climb[1].uppercased().hasPrefix("V") ? climb[1].uppercased() : climb[1].lowercased()
            let scale: GradeScale = grade.hasPrefix("V") ? .vScale : .yds
            guard scale.level(of: grade) != nil else { return nil }
            let outcome: ClimbOutcome = has("onsighted|onsight") ? .onsight : has("flashed|flash") ? .flash : has("tried|worked|projected") ? .attempt : .send
            self = .climbs(grade: grade, scale: scale, count: Int(climb[0]) ?? 1, outcome: outcome)
        } else if has("water|drank"), let pair = groups(#"(\d+(?:[.,]\d+)?)\s*(ml|l|liters?|litres?|oz|ounces?|cups?|glass(?:es)?)\b"#), let value = number(pair[0]) {
            let kind = pair[1].lowercased()
            // A cup is 8 US fluid ounces.
            let ml = kind == "ml" ? value : kind.hasPrefix("l") ? value * 1_000 : kind.hasPrefix("o") ? Units.milliliters(fluidOunces: value) : Units.milliliters(fluidOunces: value * 8)
            guard ml > 0, ml <= 10_000 else { return nil }
            self = .intake(.water, amount: ml.rounded(), name: nil)
        } else if has("caffeine|coffee|espresso|energy drink|tea|preworkout|pre-workout"), let pair = groups(#"(\d+)\s*mg\b"#), let value = number(pair[0]) {
            guard value > 0, value <= 1_000 else { return nil }
            self = .intake(.caffeine, amount: value, name: ["coffee", "espresso", "tea"].first { has($0) })
        } else if has("creatine|electrolytes"), let pair = groups(#"(\d+(?:[.,]\d+)?)\s*(mg|g)\b"#), let value = number(pair[0]) {
            let mg = pair[1].lowercased() == "g" ? value * 1_000 : value
            guard mg > 0, mg <= 20_000 else { return nil }
            self = has("creatine") ? .intake(.supplement, amount: mg, name: "creatine") : .intake(.electrolytes, amount: mg, name: nil)
        } else if has("weigh|weighed|weight|weighed in|bodyweight"), let pair = groups(#"(\d+(?:[.,]\d+)?)\s*(kg|kilos?|lbs?|pounds?)?\s*$"#), let value = number(pair[0]) {
            let kind = pair[1].lowercased()
            let kg = kind.isEmpty ? unit.kg(value) : kind.hasPrefix("k") ? value : Units.kg(pounds: value)
            guard kg > 20, kg < 400 else { return nil }
            self = .weight(kg: kg)
        } else if has("ate|had|breakfast|lunch|dinner|snack") {
            self = .meal(line)
        } else if let set = SetPhrase(line, defaultUnit: unit) {
            self = .set(set)
        } else {
            return nil
        }
    }
}
