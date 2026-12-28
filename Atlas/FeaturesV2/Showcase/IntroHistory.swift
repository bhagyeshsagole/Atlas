import Foundation
import Observation

/// One presentation decision per account, independent of the saved credentials.
@Observable final class IntroHistory {
    private let defaults: UserDefaults
    private static let device = "atlas.intro.last"
    private static let out = "out"
    private static func key(_ id: UUID) -> String { "atlas.intro.\(id.atlasId)" }
    private var revision = 0

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func deviceHistory() -> IntroHistory {
        #if DEBUG && targetEnvironment(simulator)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--atlas-isolated-auth"), let index = args.firstIndex(of: "--atlas-intro-suite"),
           let key = args.dropFirst(index + 1).first, let id = UUID(uuidString: key),
           let suite = UserDefaults(suiteName: "atlas.qa.intro.\(id.atlasId)") {
            return IntroHistory(defaults: suite)
        }
        #endif
        return IntroHistory()
    }

    /// Pure read during view construction. An account switch must never build Home for a frame.
    func needsIntro(_ entry: EntryPolicy, recovering: Bool = false) -> Bool {
        guard !recovering, case .signedIn(let id) = entry else { return false }
        _ = revision
        switch defaults.string(forKey: Self.key(id)) {
        case "seen": return false
        case "pending": return true
        default:
            guard let last = defaults.string(forKey: Self.device) else { return false }
            return last != id.atlasId
        }
    }

    func settle(_ entry: EntryPolicy, recovering: Bool = false) {
        guard !recovering else { return }
        switch entry {
        case .welcome:
            defaults.set(Self.out, forKey: Self.device)
        case .permissions(let id):
            if defaults.string(forKey: Self.key(id)) != "seen" { defaults.set("pending", forKey: Self.key(id)) }
        case .signedIn(let id):
            if needsIntro(entry) { defaults.set("pending", forKey: Self.key(id)) }
            defaults.set(id.atlasId, forKey: Self.device)
        case .restoring, .unreachable: break
        }
    }

    func finish(_ account: UUID) {
        defaults.set("seen", forKey: Self.key(account))
        revision += 1
    }

    static func erase(_ account: UUID, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(account))
        if defaults.string(forKey: device) == account.atlasId { defaults.set(out, forKey: device) }
    }
}
