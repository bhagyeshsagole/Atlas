import Foundation

/// Who measured a value. Two devices on one body measure the same night, so one of them counts.
enum DataSource: Codable, Hashable, Sendable {
    case appleWatch, whoop, phone, manual
    case other(String)

    /// From the source that Apple Health names with a sample.
    init(bundleID: String, product: String? = nil) {
        if bundleID.lowercased().contains("whoop") { self = .whoop }
        else if product?.hasPrefix("Watch") == true { self = .appleWatch }
        else if bundleID.hasPrefix("com.apple.health") { self = product?.hasPrefix("iPhone") == true ? .phone : .appleWatch }
        else { self = .other(bundleID) }
    }
}

/// SDNN and RMSSD are different measures of heart rate variability. They are separate cases so no code can average them.
enum Vital: String, Codable, CaseIterable, Sendable {
    case hrvSDNN, hrvRMSSD, restingHeartRate, sleepHours, respiratoryRate
    /// Ratios between days matter for these, so their baseline uses logarithms.
    var isLogNormal: Bool { self == .hrvSDNN || self == .hrvRMSSD }
}

struct Reading: Codable, Equatable, Sendable {
    let vital: Vital
    let source: DataSource
    /// The start of the athlete's day.
    let day: Date
    let value: Double
}

/// One reading for each day, from one device where possible.
struct DailyVital: Equatable, Sendable {
    struct Day: Equatable, Sendable {
        let day: Date
        let value: Double
        let source: DataSource
        /// The main device has nothing for this day.
        let isSubstitute: Bool
    }

    let vital: Vital
    let primary: DataSource?
    let days: [Day]

    /// The athlete's choice wins. Without one, the device with the most days in the last four weeks does, so the number
    /// doesn't jump between two devices from one day to the next.
    init(_ readings: [Reading], of vital: Vital, preferring choice: DataSource? = nil, asOf now: Date, calendar: Calendar = .current) {
        self.vital = vital
        let usable = readings.filter { $0.vital == vital && $0.value.isFinite && $0.value > 0 && $0.day <= now }
        let recent = calendar.date(byAdding: .day, value: -28, to: now) ?? now
        let counts = Dictionary(grouping: usable.filter { $0.day >= recent }, by: \.source).mapValues { Set($0.map(\.day)).count }
        func rank(_ source: DataSource) -> Int {
            switch source { case .manual: 4; case .whoop: 3; case .appleWatch: 2; case .other: 1; case .phone: 0 }
        }
        let primary = choice.flatMap { counts[$0] == nil ? nil : $0 }
            ?? counts.max { ($0.value, rank($0.key)) < ($1.value, rank($1.key)) }?.key
        self.primary = primary
        days = Dictionary(grouping: usable, by: { calendar.startOfDay(for: $0.day) }).compactMap { day, found in
            // The same device can deliver a corrected value for a day. The later one replaces it.
            guard let best = found.last(where: { $0.source == primary }) ?? found.max(by: { rank($0.source) < rank($1.source) }) else { return nil }
            return Day(day: day, value: best.value, source: best.source, isSubstitute: best.source != primary)
        }.sorted { $0.day < $1.day }
    }
}

// MARK: - Sessions

/// A workout as one device or the athlete recorded it.
struct RecordedSession: Equatable, Identifiable, Sendable {
    let id: UUID
    var type: String
    var source: DataSource
    var start: Date
    var end: Date
    var energyKcal: Double?
    var distanceKm: Double?
    var averageHeartRate: Double?
    /// Logged in Atlas with sets or climbs.
    var hasDetail = false

    var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }
}

enum SessionMerge {
    struct Merged: Equatable, Sendable {
        var session: RecordedSession
        /// Every record that describes this workout, with the kept one.
        var sources: [DataSource]
    }

    /// Records of one workout from several devices become one. Values are filled in and never added together.
    static func merge(_ sessions: [RecordedSession]) -> [Merged] {
        sessions.sorted { ($0.start, rank($0)) < ($1.start, rank($1)) }.reduce(into: []) { merged, next in
            guard let index = merged.lastIndex(where: { sameWorkout($0.session, next) }) else {
                return merged.append(Merged(session: next, sources: [next.source]))
            }
            let kept = rank(merged[index].session) >= rank(next) ? merged[index].session : next
            let other = kept == next ? merged[index].session : next
            var result = kept
            result.energyKcal = kept.energyKcal ?? other.energyKcal
            result.distanceKm = kept.distanceKm ?? other.distanceKm
            result.averageHeartRate = kept.averageHeartRate ?? other.averageHeartRate
            merged[index] = Merged(session: result, sources: merged[index].sources + (merged[index].sources.contains(next.source) ? [] : [next.source]))
        }
    }

    /// A strap often calls a session "other", so an unknown type matches any type.
    private static func sameWorkout(_ a: RecordedSession, _ b: RecordedSession) -> Bool {
        guard a.type == b.type || a.type == "other" || b.type == "other" else { return false }
        let shared = min(a.end, b.end).timeIntervalSince(max(a.start, b.start))
        let shorter = min(a.end.timeIntervalSince(a.start), b.end.timeIntervalSince(b.start))
        return shorter > 0 ? shared / shorter > 0.5 : abs(a.start.timeIntervalSince(b.start)) <= 90
    }

    private static func rank(_ session: RecordedSession) -> Int {
        if session.hasDetail { return 5 }
        return switch session.source { case .manual: 4; case .appleWatch: 3; case .whoop: 2; case .other: 1; case .phone: 0 }
    }
}

// MARK: - The athlete's day

enum AthleteDay {
    /// A session that ends at 1 in the morning belongs to the evening before.
    static let rollover = 4

    /// The start of the day an activity belongs to, in the time zone it happened in.
    static func of(_ date: Date, calendar: Calendar = .current) -> Date {
        let hour = calendar.component(.hour, from: date)
        let day = calendar.startOfDay(for: date)
        return hour < rollover ? calendar.date(byAdding: .day, value: -1, to: day) ?? day : day
    }

    /// Sleep counts for the day the athlete woke up.
    static func ofSleep(endingAt end: Date, calendar: Calendar = .current) -> Date { calendar.startOfDay(for: end) }
}
