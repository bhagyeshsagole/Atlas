import Foundation

/// Short-lived drafts owned by the presented form. Never persist credentials.
struct AccessState: Equatable {
    enum Mode { case signIn, create }
    enum Field: Hashable { case email, password, confirmation }
    enum Operation: Equatable { case signIn, create, reset, updatePassword }

    private(set) var mode = Mode.signIn
    private(set) var inFlight: Operation?
    var email = ""
    var password = ""
    var confirmation = ""

    var address: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    var canReset: Bool { !address.isEmpty && inFlight == nil }
    var canSubmit: Bool { canReset && password.count >= 6 }
    var canRecover: Bool { inFlight == nil && password.count >= 6 && password == confirmation }
    var submission: Operation { mode == .signIn ? .signIn : .create }

    func nextField(after field: Field, recovering: Bool) -> Field? {
        switch field {
        case .email: .password
        case .password: recovering ? .confirmation : nil
        case .confirmation: nil
        }
    }

    mutating func toggleMode() {
        guard inFlight == nil else { return }
        mode = mode == .signIn ? .create : .signIn
    }

    mutating func begin(_ action: Operation) -> Bool {
        switch action {
        case .reset: guard canReset else { return false }
        case .updatePassword: guard canRecover else { return false }
        case .signIn, .create: guard canSubmit && action == submission else { return false }
        }
        inFlight = action
        return true
    }

    mutating func finish() {
        inFlight = nil
    }
}
