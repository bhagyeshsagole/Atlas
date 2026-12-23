import Foundation

/// The presentation layer never infers an account from cached health or widget data.
enum EntryPolicy: Equatable, Sendable {
    case restoring
    /// This device has a saved session, but the server has not confirmed it yet.
    case unreachable
    case welcome
    case permissions(UUID)
    case signedIn(UUID)

    init(restoring: Bool, account: UUID?, onboarded: Bool, reachable: Bool = true) {
        if restoring {
            self = reachable ? .restoring : .unreachable
        } else if let account {
            self = onboarded ? .signedIn(account) : .permissions(account)
        } else {
            self = .welcome
        }
    }

    func permits(_ owner: UUID) -> Bool {
        self == .signedIn(owner)
    }
}
