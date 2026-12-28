import Foundation
import os

/// Measuring points for Instruments and performance tests. They cost next to nothing while nobody records.
@MainActor
enum Speed {
    enum Point: String, CaseIterable, Sendable {
        /// From the start of the app until today can be read.
        case start
        /// From a saved entry until the dots have changed.
        case save
        case tab, month, goal
    }

    private static let poster = OSSignposter(subsystem: "com.bhagyesh.Atlas", category: "Speed")
    private static var open: [Point: (state: OSSignpostIntervalState, since: ContinuousClock.Instant)] = [:]
    /// The last length of each, for tests and the debug menu.
    private(set) static var last: [Point: Duration] = [:]

    /// A second `begin` starts the measurement again.
    static func begin(_ point: Point) {
        if let old = open[point] { poster.endInterval("Speed", old.state) }
        open[point] = (poster.beginInterval("Speed", id: poster.makeSignpostID(), "\(point.rawValue)"), .now)
    }

    /// Does nothing without a `begin`, so a screen can call it each time it appears.
    static func end(_ point: Point) {
        guard let now = open.removeValue(forKey: point) else { return }
        poster.endInterval("Speed", now.state)
        last[point] = .now - now.since
    }
}
