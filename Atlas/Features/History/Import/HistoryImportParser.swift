//
//  HistoryImportParser.swift
//  Atlas
//
//  What this file is:
//  - A resilient, offline parser that turns messy workout text into imported sessions.
//
//  Key behaviors:
//  - Never throws for messy input; returns best-effort sessions + warnings.
//  - Splits multi-day pastes into separate buckets (or one Undated bucket).
//  - Supports reps-only (bodyweight) sets and mixed separators/typos.
//
//  Why it exists:
//  - The previous OpenAI-driven parser was brittle, failed on multi-day pastes, and rejected reps-only lines.
//

import Foundation

struct ImportWarning: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let line: String?
}

struct ImportResult: Equatable {
    let sessions: [ImportedSession]
    let warnings: [ImportWarning]
    let usedFallbackDate: Bool

    var totalExercises: Int {
        sessions.reduce(0) { $0 + $1.exercises.count }
    }

    var totalSets: Int {
        sessions.reduce(0) { partial, session in
            partial + session.exercises.reduce(0) { $0 + $1.sets.count }
        }
    }
}

enum HistoryImportParser {
    private struct DayBucket {
        var title: String
        var date: Date?
        var lines: [String]
    }

    private static let calendar = Calendar.current

    /// Entry point used by HistoryImportService.
    static func parse(text: String, preferredUnit: WorkoutUnits, now: Date = Date()) -> ImportResult {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return ImportResult(sessions: [], warnings: [ImportWarning(message: "No workout text supplied.", line: nil)], usedFallbackDate: true)
        }

        var warnings: [ImportWarning] = []
        let normalizedLines = normalizeLines(from: trimmed)
        let buckets = splitIntoBuckets(normalizedLines, now: now, warnings: &warnings)

        var sessions: [ImportedSession] = []
        var usedFallbackDate = false

        for bucket in buckets {
            let parsed = parseBucket(bucket, preferredUnit: preferredUnit, now: now, warnings: &warnings)
            if let session = parsed.session, session.isValid {
                sessions.append(session)
                if parsed.usedFallbackDate { usedFallbackDate = true }
            } else if !bucket.lines.isEmpty {
                warnings.append(ImportWarning(message: "Skipped bucket with no recognizable sets.", line: bucket.title))
            }
        }

        if sessions.isEmpty {
            // Create a minimal undated bucket so import still works and UI can show something.
            let fallbackDate = calendar.startOfDay(for: now)
            let bodyweightSet = ImportedSet(weightValue: nil, weightUnit: preferredUnit.label, reps: 1, tag: SetTag.S.rawValue)
            let fallbackExercise = ImportedExercise(name: "Imported Exercise", sets: [bodyweightSet])
            let fallbackSession = ImportedSession(routineTitle: "Imported Workout", date: fallbackDate, durationMinutes: nil, exercises: [fallbackExercise])
            sessions = [fallbackSession]
            usedFallbackDate = true
            warnings.append(ImportWarning(message: "Created fallback session because no sets were parsed.", line: nil))
        }

        return ImportResult(sessions: sessions, warnings: warnings, usedFallbackDate: usedFallbackDate)
    }

    // MARK: - Normalization

    private static func normalizeLines(from raw: String) -> [String] {
        var working = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")

        // Convert leading bullets/dashes into line breaks to avoid merging exercises.
        let bulletPattern = try! NSRegularExpression(pattern: "^[\\s]*[•\\-–—‣]\\s*", options: [.anchorsMatchLines])
        working = bulletPattern.stringByReplacingMatches(in: working, options: [], range: NSRange(location: 0, length: working.utf16.count), withTemplate: "")
        working = working.replacingOccurrences(of: "•", with: "\n")
        working = working.replacingOccurrences(of: "‣", with: "\n")

        // Normalize separators and arrows.
        working = working.replacingOccurrences(of: "→", with: " -> ")
        working = working.replacingOccurrences(of: "—", with: "-")
        working = working.replacingOccurrences(of: "–", with: "-")
        working = working.replacingOccurrences(of: "|", with: ";")

        // Keep newlines, but collapse inner whitespace.
        let lines = working.components(separatedBy: .newlines)
        return lines
            .map { line in
                let collapsed = line.replacingOccurrences(of: "[\\s]+", with: " ", options: .regularExpression)
                return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { $0.isEmpty == false }
    }

    // MARK: - Bucket splitting

    private static func splitIntoBuckets(_ lines: [String], now: Date, warnings: inout [ImportWarning]) -> [DayBucket] {
        var buckets: [DayBucket] = []
        var current = DayBucket(title: "Imported Workout", date: nil, lines: [])

        for line in lines {
            if let detected = parseDate(from: line, now: now) {
                // Flush previous bucket if it has content.
                if current.lines.isEmpty == false {
                    buckets.append(current)
                }
                current = DayBucket(title: titleFor(line: line, fallback: "Imported Workout"), date: detected, lines: [])
                continue
            }

            // Allow day-of-week headers to start a new undated bucket.
            if isDayOfWeekHeader(line) {
                if current.lines.isEmpty == false {
                    buckets.append(current)
                }
                current = DayBucket(title: titleFor(line: line, fallback: "Imported Workout"), date: nil, lines: [])
                continue
            }

            current.lines.append(line)
        }

        if current.lines.isEmpty == false || buckets.isEmpty {
            buckets.append(current)
        }

        if buckets.isEmpty {
            warnings.append(ImportWarning(message: "No content detected after normalization.", line: nil))
        }

        return buckets
    }

    private static func titleFor(line: String, fallback: String) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func isDayOfWeekHeader(_ line: String) -> Bool {
        let pattern = "(?i)\\b(Mon|Tue|Wed|Thu|Fri|Sat|Sun)\\b"
        return line.range(of: pattern, options: .regularExpression) != nil && line.range(of: "\\d", options: .regularExpression) == nil
    }

    // MARK: - Bucket parsing

    private static func parseBucket(_ bucket: DayBucket, preferredUnit: WorkoutUnits, now: Date, warnings: inout [ImportWarning]) -> (session: ImportedSession?, usedFallbackDate: Bool) {
        var exercises: [ImportedExercise] = []
        var localWarnings: [ImportWarning] = []
        var lastExercise: ImportedExercise?

        for rawLine in bucket.lines {
            guard rawLine.isEmpty == false else { continue }
            let lower = rawLine.lowercased()
            let isWarmupLine = lower.contains("warmup") || lower.contains("w/u") || lower.contains("(warmup)")

            if let parsed = parseExerciseLine(rawLine, preferredUnit: preferredUnit, warmupHint: isWarmupLine, warnings: &localWarnings) {
                exercises.append(parsed)
                lastExercise = parsed
                continue
            }

            // If the line looks like extra set tokens, attach to last exercise.
            if var last = lastExercise, let tailSets = parseSets(from: rawLine, preferredUnit: preferredUnit, warmupHint: isWarmupLine, warnings: &localWarnings, carryWeight: carryWeight(from: last.sets)) {
                last = appendSets(tailSets, to: last)
                exercises.removeLast()
                exercises.append(last)
                lastExercise = last
                continue
            }

            localWarnings.append(ImportWarning(message: "Unrecognized line, skipped.", line: rawLine))
        }

        warnings.append(contentsOf: localWarnings)
        guard exercises.isEmpty == false else {
            return (nil, bucket.date == nil)
        }

        let date = bucket.date ?? calendar.startOfDay(for: now)
        let routineTitle = bucket.title.isEmpty ? "Imported Workout" : bucket.title
        let session = ImportedSession(routineTitle: routineTitle, date: date, durationMinutes: nil, exercises: exercises)
        return (session, bucket.date == nil)
    }

    private static func appendSets(_ sets: [ImportedSet], to exercise: ImportedExercise) -> ImportedExercise {
        var merged = exercise
        merged.sets.append(contentsOf: sets)
        return merged
    }

    private static func parseExerciseLine(_ line: String, preferredUnit: WorkoutUnits, warmupHint: Bool, warnings: inout [ImportWarning]) -> ImportedExercise? {
        let nameAndSets = splitNameAndSets(from: line)
        guard nameAndSets.name.isEmpty == false else { return nil }
        guard let sets = parseSets(from: nameAndSets.setsText, preferredUnit: preferredUnit, warmupHint: warmupHint, warnings: &warnings, carryWeight: nil) else {
            return nil
        }
        return ImportedExercise(name: cleanedExerciseName(nameAndSets.name), sets: sets)
    }

    private static func splitNameAndSets(from line: String) -> (name: String, setsText: String) {
        if let colonRange = line.range(of: ":") {
            let name = String(line[..<colonRange.lowerBound])
            let sets = String(line[colonRange.upperBound...])
            return (name, sets)
        }

        // If no colon, find first token that contains a digit (likely start of sets).
        let parts = line.split(separator: " ")
        if let idx = parts.firstIndex(where: { $0.rangeOfCharacter(from: .decimalDigits) != nil }) {
            let name = parts.prefix(upTo: idx).joined(separator: " ")
            let sets = parts.suffix(from: idx).joined(separator: " ")
            return (name, sets)
        }

        return (line, "")
    }

    private static func cleanedExerciseName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower == "warmup" || lower == "warm-up" || lower == "w/u" {
            return "Warmup"
        }
        return trimmed.isEmpty ? "Unknown Exercise" : trimmed
    }

    // MARK: - Set parsing

    private struct ParsedSetToken {
        let weight: Double?
        let unit: WorkoutUnits
        let reps: Int
        let tag: SetTag
    }

    private static func parseSets(from text: String, preferredUnit: WorkoutUnits, warmupHint: Bool, warnings: inout [ImportWarning], carryWeight: (Double, WorkoutUnits)?) -> [ImportedSet]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }

        var tokens: [ParsedSetToken] = []
        var lastWeight = carryWeight?.0
        var lastUnit = carryWeight?.1 ?? preferredUnit

        // Split on drop-set arrow first so we can tag DS sets.
        let dropParts = trimmed.replacingOccurrences(of: "->", with: "->").components(separatedBy: "->")

        for (segmentIndex, segment) in dropParts.enumerated() {
            let isDrop = segmentIndex > 0
            let replaced = segment.replacingOccurrences(of: "+", with: ";").replacingOccurrences(of: "/", with: ";")
            let parts = replaced.components(separatedBy: CharacterSet(charactersIn: ";,"))
            for rawPart in parts {
                let part = rawPart.trimmingCharacters(in: .whitespaces)
                guard part.isEmpty == false else { continue }

                if let triple = matchTripleToken(part) {
                    let unit = triple.unit ?? preferredUnit
                    lastWeight = triple.weight
                    lastUnit = unit
                    let tag: SetTag = isDrop ? .DS : (warmupHint ? .W : .S)
                    for _ in 0..<triple.setCount {
                        tokens.append(ParsedSetToken(weight: triple.weight, unit: unit, reps: triple.reps, tag: tag))
                    }
                    continue
                }

                if let weightReps = matchWeightReps(part) {
                    let unit = weightReps.unit ?? lastUnit
                    lastWeight = weightReps.weight
                    lastUnit = unit
                    let tag: SetTag = isDrop ? .DS : (warmupHint ? .W : .S)
                    tokens.append(ParsedSetToken(weight: weightReps.weight, unit: unit, reps: weightReps.reps, tag: tag))
                    continue
                }

                if let repsOnly = matchRepsOnly(part) {
                    let tag: SetTag = isDrop ? .DS : (warmupHint ? .W : .S)
                    let weightValue = lastWeight
                    tokens.append(ParsedSetToken(weight: weightValue, unit: lastUnit, reps: repsOnly, tag: tag))
                    continue
                }

                if matchWeightOnly(part) != nil {
                    warnings.append(ImportWarning(message: "Skipped token with weight but no reps.", line: part))
                    continue
                }

                warnings.append(ImportWarning(message: "Unrecognized set token skipped.", line: part))
            }
        }

        guard tokens.isEmpty == false else { return nil }

        return tokens.map {
            ImportedSet(
                weightValue: $0.weight,
                weightUnit: $0.unit.label,
                reps: $0.reps,
                tag: $0.tag.rawValue
            )
        }
    }

    private static func matchTripleToken(_ text: String) -> (weight: Double, unit: WorkoutUnits?, reps: Int, setCount: Int)? {
        let pattern = "^(\\d+(?:\\.\\d+)?)\\s*(kg|lb|lbs)?\\s*[x×]\\s*(\\d+)\\s*[x×]\\s*(\\d+)\\w*$"
        guard let match = text.firstMatch(for: pattern) else { return nil }
        let weight = Double(match[1]) ?? 0
        let unit = parsedUnit(from: match[2])
        let reps = Int(match[3]) ?? 0
        let setCount = Int(match[4]) ?? 1
        return (weight, unit, reps, max(setCount, 1))
    }

    private static func matchWeightReps(_ text: String) -> (weight: Double, unit: WorkoutUnits?, reps: Int)? {
        let pattern = "^(\\d+(?:\\.\\d+)?)\\s*(kg|lb|lbs)?\\s*[x×]\\s*(\\d+)\\w*$"
        guard let match = text.firstMatch(for: pattern) else { return nil }
        let weight = Double(match[1]) ?? 0
        let unit = parsedUnit(from: match[2])
        let reps = Int(match[3]) ?? 0
        return (weight, unit, reps)
    }

    private static func matchRepsOnly(_ text: String) -> Int? {
        let pattern = "^(?:[x×]\\s*)?(\\d{1,3})(?:\\s*(reps|r))?$"
        guard let match = text.firstMatch(for: pattern) else { return nil }
        return Int(match[1])
    }

    private static func matchWeightOnly(_ text: String) -> Double? {
        let pattern = "^(\\d+(?:\\.\\d+)?)\\s*(kg|lb|lbs)$"
        guard let match = text.firstMatch(for: pattern) else { return nil }
        return Double(match[1])
    }

    private static func carryWeight(from sets: [ImportedSet]) -> (Double, WorkoutUnits)? {
        guard let last = sets.last, let weight = last.weightValue else { return nil }
        return (weight, WorkoutUnits(from: last.weightUnit))
    }

    // MARK: - Date parsing

    private static func parseDate(from line: String, now: Date) -> Date? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.range(of: "\\d", options: .regularExpression) != nil else { return nil }

        let formats = [
            "yyyy-MM-dd",
            "MM/dd/yyyy",
            "M/d/yyyy",
            "MM/dd/yy",
            "M/d/yy",
            "MMM d, yyyy",
            "MMM d",
            "MMMM d",
            "d MMM yyyy",
            "d MMM",
            "EEE MMM d",
            "EEE M/d"
        ]

        for format in formats {
            let formatter = DateFormatter()
            formatter.dateFormat = format
            formatter.locale = Locale(identifier: "en_US_POSIX")
            if let date = formatter.date(from: trimmed) {
                return calendar.startOfDay(for: date)
            }
        }

        // Numeric forms like 1/20 without year: assume current year.
        let slashPattern = "^(\\d{1,2})/(\\d{1,2})(?:/(\\d{2,4}))?$"
        if let match = trimmed.firstMatch(for: slashPattern) {
            let month = Int(match[1]) ?? calendar.component(.month, from: now)
            let day = Int(match[2]) ?? calendar.component(.day, from: now)
            let year: Int
            if match.count > 3, match[3].isEmpty == false, let parsed = Int(match[3]) {
                year = parsed < 100 ? 2000 + parsed : parsed
            } else {
                year = calendar.component(.year, from: now)
            }
            var components = DateComponents()
            components.year = year
            components.month = month
            components.day = day
            if let date = calendar.date(from: components) {
                return calendar.startOfDay(for: date)
            }
        }

        return nil
    }
}

// MARK: - Helpers

private func parsedUnit(from raw: String?) -> WorkoutUnits? {
    guard let raw, raw.isEmpty == false else { return nil }
    return raw.lowercased().contains("lb") ? .lb : .kg
}

private extension String {
    func firstMatch(for pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(location: 0, length: utf16.count)
        guard let match = regex.firstMatch(in: self, options: [], range: range) else { return nil }
        var groups: [String] = []
        for idx in 0..<match.numberOfRanges {
            let range = match.range(at: idx)
            if range.location != NSNotFound, let swiftRange = Range(range, in: self) {
                groups.append(String(self[swiftRange]))
            } else {
                groups.append("")
            }
        }
        return groups
    }
}
