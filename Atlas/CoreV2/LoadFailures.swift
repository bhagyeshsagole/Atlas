import Foundation

/// The parts of a service whose last load failed. What was loaded before stays, so a screen can keep it and
/// offer to try again, or say that loading failed when it has nothing to show.
struct LoadFailures<Part: Hashable> {
    private var parts: Set<Part> = []

    var isEmpty: Bool { parts.isEmpty }
    func contains(_ part: Part) -> Bool { parts.contains(part) }

    /// A load that was cancelled, as when a screen closes, says nothing about the data.
    mutating func record(_ part: Part, _ error: (any Error)? = nil) {
        guard let error else {
            parts.remove(part)
            return
        }
        if error.isCancellation { return }
        parts.insert(part)
    }
}

extension Error {
    var isCancellation: Bool { self is CancellationError || (self as? URLError)?.code == .cancelled }
}

/// A value that an update writes even when it is nil. The encoder leaves out an optional that is nil, and the
/// server would then keep what the athlete removed. Leave the whole field out when the athlete never saw the
/// saved value, so that a form that opened empty doesn't erase it.
struct OrNull<Value: Encodable>: Encodable {
    let value: Value?

    init(_ value: Value?) { self.value = value }

    /// Nil, which leaves the field out, when there is no new value and the saved one was never shown.
    init?(_ value: Value?, shown: Bool) {
        guard value != nil || shown else { return nil }
        self.value = value
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value { try container.encode(value) } else { try container.encodeNil() }
    }
}
