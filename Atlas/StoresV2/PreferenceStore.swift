import Foundation
import Observation

/// Choices about the app that follow the person to a new phone.
@MainActor @Observable
final class PreferenceStore {
    private let context: AthleteContext

    init(_ context: AthleteContext) { self.context = context }

    var current: AthletePreferences { context.records.find(context.account, .preferences) ?? AthletePreferences(id: context.account) }

    /// Assigned, never chosen. They change when the person changes their sex under About you.
    var colors: ColorSet { .assigned(to: current.sex) }
    /// False when Atlas started while the phone was locked. Then the answers below are only the usual ones, and the look of the last start has to stay.
    var isKnown: Bool { context.records.revision >= 0 && context.records.isOpen }
    /// What the person picked. Nil while they haven't.
    var background: Backdrop? { current.background }
    /// False while an answer from another phone can still arrive.
    var asksAboutPerson: Bool { current.sex == nil && context.records.status != .loading }

    /// Changes one choice and keeps the others.
    func change(_ edit: (inout AthletePreferences) -> Void) {
        var next = current
        edit(&next)
        guard next != current else { return }
        context.records.save(next, .preferences)
        remember()
    }

    /// Takes the sex, the year of birth and the height from Apple Health where the person hasn't answered.
    func fillFromHealth() async {
        let choice = current
        guard context.records.status != .loading, choice.sex == nil || choice.birthYear == nil || choice.heightCm == nil else { return }
        let facts = await context.health.person()
        change { $0.fill(from: facts) }
    }

    // MARK: - The first frame

    private nonisolated static let key = "atlas.colorSet"

    /// The colors this phone showed last, for the moment before the account is known.
    nonisolated static func lastColors(in defaults: UserDefaults = .standard) -> ColorSet { defaults.string(forKey: key).flatMap(ColorSet.init(rawValue:)) ?? .oceanCoral }

    /// Keeps the colors for the next start, also after another phone changed them.
    func remember() { context.defaults.set(colors.rawValue, forKey: Self.key) }

    nonisolated static func forget(in defaults: UserDefaults) { defaults.removeObject(forKey: key) }
}
