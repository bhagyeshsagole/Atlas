import Foundation
import OSLog

enum ReviewPositiveMoment: String, Sendable {
    case workoutCompleted
    case personalRecord
    case streakIncreased
    case positiveFeedback
}

struct ReviewPromptPolicy: Sendable {
    let minimumSessions: Int
    let minimumDaysInstalled: Int
    let minimumPositiveMoments: Int
    let cooldownDays: Int

    static let atlas = ReviewPromptPolicy(
        minimumSessions: 3,
        minimumDaysInstalled: 3,
        minimumPositiveMoments: 3,
        cooldownDays: 90
    )

    func isEligible(
        sessions: Int,
        daysInstalled: Int,
        positiveMoments: Int,
        daysSinceLastAttempt: Int?,
        attemptedCurrentVersion: Bool
    ) -> Bool {
        guard !attemptedCurrentVersion,
              sessions >= minimumSessions,
              daysInstalled >= minimumDaysInstalled,
              positiveMoments >= minimumPositiveMoments else { return false }
        return daysSinceLastAttempt.map { $0 >= cooldownDays } ?? true
    }
}

@MainActor
final class ReviewPromptManager {
    static let shared = ReviewPromptManager()

    private enum Key {
        static let installDate = "review.installDate"
        static let sessionCount = "review.sessionCount"
        static let positiveMoments = "review.positiveMoments"
        static let lastAttemptDate = "review.lastAttemptDate"
        static let lastAttemptVersion = "review.lastAttemptVersion"
    }

    private let defaults: UserDefaults
    private let policy: ReviewPromptPolicy

    init(defaults: UserDefaults = .standard, policy: ReviewPromptPolicy = .atlas) {
        self.defaults = defaults
        self.policy = policy
    }

    func beginSession() {
        if defaults.object(forKey: Key.installDate) == nil {
            defaults.set(Date(), forKey: Key.installDate)
        }
        defaults.set(defaults.integer(forKey: Key.sessionCount) + 1, forKey: Key.sessionCount)
    }

    func record(_ moment: ReviewPositiveMoment) {
        defaults.set(defaults.integer(forKey: Key.positiveMoments) + 1, forKey: Key.positiveMoments)
        AppLogger.general.info("Review positive moment recorded: \(moment.rawValue, privacy: .public)")
    }

    func requestIfEligible(using request: @MainActor () -> Void) {
        guard isEligible else { return }
        recordAttempt()
        request()
    }

    var isEligible: Bool {
        policy.isEligible(
            sessions: defaults.integer(forKey: Key.sessionCount),
            daysInstalled: days(from: installDate, to: Date()),
            positiveMoments: defaults.integer(forKey: Key.positiveMoments),
            daysSinceLastAttempt: lastAttemptDate.map { days(from: $0, to: Date()) },
            attemptedCurrentVersion: defaults.string(forKey: Key.lastAttemptVersion) == appVersion
        )
    }

    var debugSummary: String {
        "Sessions \(defaults.integer(forKey: Key.sessionCount)), moments \(defaults.integer(forKey: Key.positiveMoments)), eligible \(isEligible ? "yes" : "no")"
    }

    #if DEBUG
    func debugRequest(using request: @MainActor () -> Void) {
        request()
    }

    func resetDebugState() {
        [Key.installDate, Key.sessionCount, Key.positiveMoments, Key.lastAttemptDate, Key.lastAttemptVersion]
            .forEach(defaults.removeObject(forKey:))
    }
    #endif

    private var installDate: Date {
        defaults.object(forKey: Key.installDate) as? Date ?? Date()
    }

    private var lastAttemptDate: Date? {
        defaults.object(forKey: Key.lastAttemptDate) as? Date
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
    }

    private func recordAttempt() {
        defaults.set(Date(), forKey: Key.lastAttemptDate)
        defaults.set(appVersion, forKey: Key.lastAttemptVersion)
        AppLogger.general.info("App Store review prompt requested")
    }

    private func days(from start: Date, to end: Date) -> Int {
        max(0, Calendar.current.dateComponents([.day], from: start, to: end).day ?? 0)
    }
}
