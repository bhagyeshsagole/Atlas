import Foundation
import UserNotifications

/// Puts the reminders that `AlertPlan` picked into the notification center. It replaces only its own requests.
@MainActor
struct AlertScheduler {
    /// The words of one reminder. The interface writes them, and one without words isn't scheduled.
    struct Words: Equatable, Sendable { var title: String, body: String }

    struct Sent: Codable, Equatable, Sendable { var topic: AlertPlan.Topic, id: String, date: Date }

    static let prefix = "athlete-alert."
    let account: UUID
    var center = UNUserNotificationCenter.current()
    var defaults = UserDefaults.standard
    var now: () -> Date = { .now }

    private var key: String { "athlete.\(account.uuidString.lowercased()).sentAlerts" }

    /// What went out in the last two weeks. A planned reminder counts once its time has passed.
    var sent: [Sent] {
        (defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Sent].self, from: $0) } ?? []).filter { $0.date <= now() && now().timeIntervalSince($0.date) < 14 * 86_400 }
    }

    func schedule(_ today: TodayStore, inSession: Bool = false, words: @MainActor (AlertPlan.Item) -> Words?) async {
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let history = sent
        let plan = today.alerts(delivered: history.map { (topic: $0.topic, id: $0.id, date: $0.date) }, silent: .saved(in: defaults), inSession: inSession)
        var planned: [Sent] = []
        for item in plan.send {
            guard let words = words(item), let request = Self.request(for: item, words: words, account: account, now: now()) else { continue }
            if (try? await center.add(request)) != nil { planned.append(Sent(topic: item.topic, id: item.id, date: item.fireAt)) }
        }
        defaults.set(try? JSONEncoder().encode(history + planned), forKey: key)
    }

    /// Takes back one reminder that has nothing left to say, such as a step that was just done.
    func cancel(_ id: String) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.prefix + id])
        let all = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([Sent].self, from: $0) } ?? []
        let left = all.filter { $0.id != id || $0.date <= now() }
        if left != all { defaults.set(try? JSONEncoder().encode(left), forKey: key) }
    }

    /// Health values stay out of the text, because the Lock Screen shows it. The words closure has to respect that too.
    static func request(for item: AlertPlan.Item, words: Words, account: UUID, now: Date) -> UNNotificationRequest? {
        let wait = item.fireAt.timeIntervalSince(now)
        guard wait > 0 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = words.title
        content.body = words.body
        content.threadIdentifier = item.topic.rawValue
        content.sound = .default
        content.userInfo = ["version": 1, "type": "athlete_alert", "eventID": item.id, "accountID": account.uuidString, "topic": item.topic.rawValue]
        return UNNotificationRequest(identifier: prefix + item.id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false))
    }

    func forget() async {
        let own = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: own)
    }
}

/// Rings when a rest between sets ends, and shortly before the next hang, while the phone is locked.
/// A changed timer replaces its own requests. The words are drafts for the interface to review.
@MainActor
enum TimerAlert {
    nonisolated static let prefix = "athlete-timer."
    private static let most = 20

    static func rest(_ rest: RestInterval?, exercise: String?) {
        set(.restOver, at: rest.map { [$0.endsAt] } ?? [], words: .init(title: "Rest finished", body: exercise.map { "Start your next set of \($0)." } ?? "Start your next set."))
    }

    static func hang(_ clock: IntervalClock?) {
        let dates = clock?.cues(after: .now).filter { $0.cue == .warning }.map(\.date) ?? []
        set(.hangTimer, at: dates, words: .init(title: "Hang starting soon", body: "Your next hang starts in \(clock?.plan.warning ?? 10) seconds."))
    }

    private static func set(_ topic: AlertPlan.Topic, at dates: [Date], words: AlertScheduler.Words) {
        guard let stores = AthleteSession.shared.stores else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<most).map { "\(prefix)\(topic.rawValue).\($0)" })
        guard !stores.today.off.contains(topic) else { return }
        for request in requests(topic, at: dates, words: words, account: stores.account, now: .now) { center.add(request, withCompletionHandler: nil) }
    }

    static func requests(_ topic: AlertPlan.Topic, at dates: [Date], words: AlertScheduler.Words, account: UUID, now: Date) -> [UNNotificationRequest] {
        dates.filter { $0 > now }.sorted().prefix(most).enumerated().map { index, date in
            let content = UNMutableNotificationContent(), id = "\(prefix)\(topic.rawValue).\(index)"
            content.title = words.title
            content.body = words.body
            content.threadIdentifier = topic.rawValue
            content.sound = .default
            content.userInfo = ["version": 1, "type": "athlete_alert", "eventID": id, "accountID": account.uuidString, "topic": topic.rawValue]
            return UNNotificationRequest(identifier: id, content: content, trigger: UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSince(now), repeats: false))
        }
    }
}
