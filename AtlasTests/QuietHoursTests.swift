import Foundation
import Testing
import UserNotifications
@testable import Atlas

@Suite("P6-04 silent hours")
struct QuietHoursTests {
    private let night = QuietHours(start: 22 * 60, end: 7 * 60)

    @Test("A period can cross midnight. Its start is quiet and its end is not", arguments: [
        (21, 59, false), (22, 0, true), (23, 59, true), (0, 0, true), (6, 59, true), (7, 0, false), (12, 0, false)
    ])
    func overnight(_ hour: Int, _ minute: Int, _ expected: Bool) {
        #expect(night.contains(hour: hour, minute: minute) == expected)
    }

    @Test("A period within one day, and equal times")
    func daytime() {
        let nap = QuietHours(start: 13 * 60, end: 14 * 60)
        #expect(nap.contains(hour: 13, minute: 30) && !nap.contains(hour: 14, minute: 0) && !nap.contains(hour: 2, minute: 0))
        let none = QuietHours(start: 480, end: 480)
        #expect(!none.contains(hour: 8, minute: 0) && !none.contains(hour: 0, minute: 0))
    }

    @Test("The morning check-in waits, and the evening reminder is skipped")
    func reminders() throws {
        #expect(DailyReminder.morning(hour: 6, minute: 30, silent: night) == DateComponents(hour: 7, minute: 0))
        #expect(DailyReminder.morning(hour: 8, minute: 15, silent: night) == DateComponents(hour: 8, minute: 15))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Chicago"))
        let noon = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 22, hour: 12)))
        #expect(DailyReminder.evening(hour: 22, minute: 0, silent: night, now: noon, calendar: calendar) == nil)
        #expect(DailyReminder.evening(hour: 21, minute: 30, silent: night, now: noon, calendar: calendar)?.hour == 21)
    }

    @Test("The clock is local, so the same moment can be quiet in one place and not in another")
    func zones() throws {
        let moment = try Date("2026-12-22T05:00:00Z", strategy: .iso8601)
        for (zone, expected) in [("America/Chicago", true), ("Asia/Kolkata", false)] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try #require(TimeZone(identifier: zone))
            #expect(night.contains(moment, calendar: calendar) == expected, "\(zone)")
        }
    }

    @Test("It is off until chosen, and an alert in silent hours has no sound")
    func saved() throws {
        let name = "atlas.test." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(QuietHours.saved(in: defaults) == nil)
        QuietHours.save(night, in: defaults)
        #expect(QuietHours.saved(in: defaults) == night)
        QuietHours.save(nil, in: defaults)
        #expect(QuietHours.saved(in: defaults) == nil)

        let content = UNMutableNotificationContent()
        content.sound = .default
        content.soften(for: nil)
        #expect(content.sound != nil && content.interruptionLevel == .active)
        content.soften(for: QuietHours(start: 0, end: 24 * 60))
        #expect(content.sound == nil && content.interruptionLevel == .passive)
    }
}
