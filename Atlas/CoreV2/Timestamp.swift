import Foundation

/// Reads and writes the times of a Supabase answer, which can have fractional seconds or not.
enum Timestamp {
    static func date(_ value: String) -> Date? {
        quick(value)
            ?? (try? Date(value, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(value, strategy: .iso8601))
    }

    /// `2026-12-14T18:00:00.123Z`, in UTC and with milliseconds.
    static func text(_ date: Date) -> String {
        // Microseconds first, or .123 becomes .122 because no `Double` is exactly .123.
        let all = ((date.timeIntervalSince1970 * 1_000_000).rounded() / 1_000).rounded(.down)
        // Apple counts the years before 1583 in the old calendar, and `Date.distantPast` is one of them.
        guard all.isFinite, all >= -12_000_000_000_000, all < 253_402_300_800_000 else { return date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true)) }
        let count = Int64(all), day = Int(count.floored(by: 86_400_000)), rest = Int(count - Int64(day) * 86_400_000)
        let (year, month, date) = civil(day)
        return String(unsafeUninitializedCapacity: 24) { out in
            var at = 0
            func put(_ number: Int, _ digits: Int, _ after: UInt8) {
                var number = number
                for index in stride(from: at + digits - 1, through: at, by: -1) { out[index] = 48 + UInt8(number % 10); number /= 10 }
                out[at + digits] = after
                at += digits + 1
            }
            put(year, 4, 45); put(month, 2, 45); put(date, 2, 84)
            put(rest / 3_600_000, 2, 58); put(rest / 60_000 % 60, 2, 58); put(rest / 1_000 % 60, 2, 46); put(rest % 1_000, 3, 90)
            return at
        }
    }

    // MARK: - Without a formatter

    /// The one shape the server and this phone use. A training log has tens of thousands of them, and a formatter takes most of the time it needs to open.
    private static func quick(_ value: String) -> Date? {
        var value = value
        return value.withUTF8 { text -> Date? in
            func number(_ start: Int, _ count: Int) -> Int? {
                var total = 0
                for index in start..<start + count {
                    guard case let digit = Int(text[index]) - 48, (0...9).contains(digit) else { return nil }
                    total = total * 10 + digit
                }
                return total
            }
            guard text.count >= 20, text[4] == 45, text[7] == 45, text[10] == 84, text[13] == 58, text[16] == 58,
                  let year = number(0, 4), let month = number(5, 2), let day = number(8, 2), let hour = number(11, 2), let minute = number(14, 2), let second = number(17, 2),
                  year >= 1_600, (1...12).contains(month), day >= 1, hour < 24, minute < 60, second < 60 else { return nil }
            let days = Self.days(year, month, day)
            // 31 November would become 1 December.
            guard civil(days) == (year, month, day) else { return nil }
            var index = 19, part = 0.0, unit = 0.1
            if text[index] == 46 {
                index += 1
                while index < text.count, case let digit = Int(text[index]) - 48, (0...9).contains(digit) { part += Double(digit) * unit; unit /= 10; index += 1 }
                guard unit < 0.1, index < text.count else { return nil }
            }
            var offset = 0
            if text[index] == 90 { guard index + 1 == text.count else { return nil } } else {
                guard text[index] == 43 || text[index] == 45, index + 6 == text.count, text[index + 3] == 58, let hours = number(index + 1, 2), let minutes = number(index + 4, 2) else { return nil }
                offset = (hours * 60 + minutes) * (text[index] == 45 ? -60 : 60)
            }
            // Whole milliseconds, so that writing and reading a time gives the same one.
            let whole = days * 86_400 + hour * 3_600 + minute * 60 + second - offset
            return Date(timeIntervalSince1970: Double(whole) + (part * 1_000_000).rounded() / 1_000_000)
        }
    }

    /// Days since 1 January 1970, after Howard Hinnant's `days_from_civil`.
    private static func days(_ year: Int, _ month: Int, _ day: Int) -> Int {
        let year = month <= 2 ? year - 1 : year, era = Int(Int64(year).floored(by: 400)), ofEra = year - era * 400
        let ofYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        return era * 146_097 + ofEra * 365 + ofEra / 4 - ofEra / 100 + ofYear - 719_468
    }

    private static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let days = days + 719_468, era = Int(Int64(days).floored(by: 146_097)), ofEra = days - era * 146_097
        let year = (ofEra - ofEra / 1_460 + ofEra / 36_524 - ofEra / 146_096) / 365
        let ofYear = ofEra - (365 * year + year / 4 - year / 100), shifted = (5 * ofYear + 2) / 153
        let month = shifted < 10 ? shifted + 3 : shifted - 9
        return (year + era * 400 + (month <= 2 ? 1 : 0), month, ofYear - (153 * shifted + 2) / 5 + 1)
    }
}

private extension Int64 {
    /// Division that rounds down, also before 1970.
    func floored(by other: Int64) -> Int64 { self >= 0 ? self / other : -((-self + other - 1) / other) }
}
