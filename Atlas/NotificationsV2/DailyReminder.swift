import Foundation

/// The two daily reminders use the athlete's local clock, so a time zone or daylight saving change keeps their hour.
enum DailyReminder {
    /// Waits for the end of silent hours, because the check-in is still useful then.
    static func morning(hour: Int, minute: Int, silent: QuietHours? = nil) -> DateComponents {
        let time = silent?.deferred(hour: hour, minute: minute) ?? (hour, minute)
        return DateComponents(hour: time.0, minute: time.1)
    }

    /// Tonight's time, or nil once it has passed. A later launch must not remind about a day that is over,
    /// and neither may a reminder that silent hours would hold until morning.
    static func evening(hour: Int, minute: Int, silent: QuietHours? = nil,
                        now: Date = .now, calendar: Calendar = .current) -> DateComponents? {
        guard silent?.contains(hour: hour, minute: minute) != true else { return nil }
        let time = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        guard let nowHour = time.hour, let nowMinute = time.minute,
              nowHour * 60 + nowMinute < hour * 60 + minute else { return nil }
        return DateComponents(year: time.year, month: time.month, day: time.day, hour: hour, minute: minute)
    }
}
