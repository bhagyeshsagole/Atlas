import Foundation

/// Everything a screen can say about one piece of content. A missing measurement is a case here and never a zero.
enum ViewState<Value> {
    case loading
    case ready(Value)
    case estimated(Value, Estimate)
    case stale(Value, lastUpdated: Date)
    /// With the last known value, when there is one.
    case offline(Value?)
    case insufficientData(daysCollected: Int, required: Int)
    case empty
    case permissionDenied(Access)
    /// The other person has to answer first.
    case pendingApproval(from: String)
    case failed(Problem)

    var value: Value? {
        switch self {
        case .ready(let value), .estimated(let value, _), .stale(let value, _): value
        case .offline(let value): value
        default: nil
        }
    }

    func map<Other>(_ change: (Value) -> Other) -> ViewState<Other> {
        switch self {
        case .loading: .loading
        case .ready(let value): .ready(change(value))
        case .estimated(let value, let estimate): .estimated(change(value), estimate)
        case .stale(let value, let date): .stale(change(value), lastUpdated: date)
        case .offline(let value): .offline(value.map(change))
        case .insufficientData(let days, let required): .insufficientData(daysCollected: days, required: required)
        case .empty: .empty
        case .permissionDenied(let access): .permissionDenied(access)
        case .pendingApproval(let name): .pendingApproval(from: name)
        case .failed(let problem): .failed(problem)
        }
    }

    /// A result worked out from this one. Without a value it keeps the reason, and an old value gives an old result.
    func then<Other>(_ next: (Value) -> ViewState<Other>) -> ViewState<Other> {
        switch self {
        case .ready(let value), .estimated(let value, _): return next(value)
        case .stale(let value, let date):
            let result = next(value)
            return result.value.map { .stale($0, lastUpdated: date) } ?? result
        case .offline(let value): return .offline(value.flatMap { next($0).value })
        case .loading: return .loading
        case .insufficientData(let days, let required): return .insufficientData(daysCollected: days, required: required)
        case .empty: return .empty
        case .permissionDenied(let access): return .permissionDenied(access)
        case .pendingApproval(let name): return .pendingApproval(from: name)
        case .failed(let problem): return .failed(problem)
        }
    }

    /// What to show after a load failed. The last value stays on screen.
    func failing(with problem: Problem, lastUpdated: Date?) -> ViewState {
        if problem == .offline { return .offline(value) }
        guard let value, let lastUpdated else { return .failed(problem) }
        return .stale(value, lastUpdated: lastUpdated)
    }
}

extension ViewState: Equatable where Value: Equatable {}
extension ViewState: Sendable where Value: Sendable {}

enum Access: String, Codable, Sendable { case health, camera, notifications, sharing, assistant }

enum Problem: Error, Equatable, Sendable {
    case offline, signedOut, notAllowed, tryLater, unreadable, other
    /// The server doesn't have this feature yet.
    case notDeployed
    /// The owner has to add a key first.
    case needsSetup(String)
}

enum Confidence: String, Codable, Comparable, Sendable, CaseIterable {
    case low, medium, high
    static func < (a: Confidence, b: Confidence) -> Bool { allCases.firstIndex(of: a)! < allCases.firstIndex(of: b)! }
}

/// How a number was worked out, for the line under it.
struct Estimate: Codable, Equatable, Sendable {
    let confidence: Confidence
    /// Names the formula and what went into it.
    let method: String
    var low: Double?
    var high: Double?
}
