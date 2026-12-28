import Foundation

/// Something worth marking. The engine says what happened, and the interface decides how it looks.
struct MilestoneEvent: Equatable, Identifiable, Sendable {
    enum Kind: Equatable, Sendable {
        case strengthRecord(StrengthLog.RecordKind, exercise: UUID, value: Double, previous: Double?)
        case firstSend(grade: String), projectSent(UUID), flash(grade: String)
        case distanceRecord(Discipline, meters: Double), fastest(meters: Double, seconds: Double, previous: Double?)
        case streak(weeks: Int), badge(Badge.Kind), brickDone(UUID), raceDone(UUID), sessionDone(Discipline)
    }

    /// How much attention it earns. Only `big` may take over the screen.
    enum Size: Int, Comparable, Sendable {
        case small, medium, big
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    /// Stays the same for the same event, so it is celebrated once.
    let id: String
    let kind: Kind
    let date: Date

    var size: Size {
        switch kind {
        // The first session sets a mark and beats nothing.
        case .strengthRecord(_, _, _, let previous): previous == nil ? .small : .medium
        case .projectSent, .raceDone: .big
        case .firstSend, .distanceRecord, .fastest, .badge, .brickDone: .medium
        case .streak(let weeks): weeks % 10 == 0 ? .medium : .small
        case .flash, .sessionDone: .small
        }
    }

    var haptic: HapticCue { size == .big ? .achievement : size == .medium ? .success : .confirm }

    /// What to show after a session: the biggest one in full and the rest as a list. Nothing repeats.
    static func present(_ events: [MilestoneEvent], seen: Set<String>) -> (hero: MilestoneEvent?, rest: [MilestoneEvent]) {
        var ids = seen
        let fresh = events.filter { ids.insert($0.id).inserted }.sorted { ($1.size, $0.date) < ($0.size, $1.date) }
        guard let first = fresh.first, first.size > .small else { return (nil, fresh) }
        return (first, Array(fresh.dropFirst()))
    }
}

/// Touch feedback by meaning. Each has a plain fallback for phones without a haptic engine.
enum HapticCue: String, Codable, CaseIterable, Sendable {
    case tick, confirm, plateOn, plateOff, countdown, go, stop, warning, success, achievement, error

    struct Beat: Equatable, Sendable { let time: Double, strength: Double, sharpness: Double, length: Double }

    /// Seconds from the start, with strength and sharpness from 0 to 1. A length of zero is a tap.
    var beats: [Beat] {
        switch self {
        case .tick: [Beat(time: 0, strength: 0.4, sharpness: 0.7, length: 0)]
        case .confirm: [Beat(time: 0, strength: 0.7, sharpness: 0.5, length: 0)]
        case .plateOn: [Beat(time: 0, strength: 0.9, sharpness: 0.3, length: 0), Beat(time: 0.05, strength: 0.4, sharpness: 0.8, length: 0)]
        case .plateOff: [Beat(time: 0, strength: 0.5, sharpness: 0.3, length: 0)]
        case .countdown: [Beat(time: 0, strength: 0.6, sharpness: 0.9, length: 0)]
        case .go: [Beat(time: 0, strength: 1, sharpness: 0.6, length: 0.25)]
        case .stop: [Beat(time: 0, strength: 0.8, sharpness: 0.4, length: 0), Beat(time: 0.12, strength: 0.8, sharpness: 0.4, length: 0)]
        case .warning: [Beat(time: 0, strength: 0.6, sharpness: 0.5, length: 0), Beat(time: 0.15, strength: 0.6, sharpness: 0.5, length: 0)]
        case .success: [Beat(time: 0, strength: 0.6, sharpness: 0.5, length: 0), Beat(time: 0.1, strength: 1, sharpness: 0.6, length: 0)]
        case .achievement: [Beat(time: 0, strength: 0.4, sharpness: 0.3, length: 0.3), Beat(time: 0.35, strength: 0.7, sharpness: 0.5, length: 0), Beat(time: 0.5, strength: 1, sharpness: 0.7, length: 0)]
        case .error: [Beat(time: 0, strength: 0.9, sharpness: 0.2, length: 0), Beat(time: 0.1, strength: 0.6, sharpness: 0.2, length: 0), Beat(time: 0.2, strength: 0.9, sharpness: 0.2, length: 0)]
        }
    }

    /// Timers the athlete relies on without looking stay on when other feedback is off.
    var isEssential: Bool { [.countdown, .go, .stop, .warning].contains(self) }
}

/// The taps that go with moving dots. They come from the same times as the drawing, so a finger feels what the eye sees.
enum DotTouch {
    /// Taps closer together than this melt into a buzz.
    static let gap = 0.05
    static let most = 14

    /// `rises` are the seconds at which new dots light up.
    static func filling(_ rises: [Double]) -> [HapticCue.Beat] {
        var times: [Double] = []
        for time in rises.sorted() where times.last.map({ time - $0 >= gap - 1e-9 }) ?? true { times.append(time) }
        guard !times.isEmpty else { return [] }
        // Evenly thinned out, with the first and the last dot kept.
        if times.count > most { times = (0..<most).map { times[$0 * (times.count - 1) / (most - 1)] } }
        let last = Double(max(times.count - 1, 1))
        var beats = times.enumerated().map { index, time in
            HapticCue.Beat(time: time, strength: times.count == 1 ? 0.55 : 0.3 + 0.35 * Double(index) / last, sharpness: 0.7, length: 0)
        }
        // A part that got a lot of dots lands softly.
        if rises.count >= 20, let end = times.last { beats.append(.init(time: end + 0.09, strength: 0.75, sharpness: 0.3, length: 0)) }
        return beats
    }

    /// Dots that go out are one soft tap.
    static let emptying = [HapticCue.Beat(time: 0, strength: 0.35, sharpness: 0.2, length: 0)]

    /// The wave from the middle to the edge. A page that comes back gets the quieter one.
    static func wave(isSoft: Bool) -> [HapticCue.Beat] {
        (0..<5).map { ring in
            let share = Double(ring) / 4
            return .init(time: 0.08 + 0.16 * Double(ring), strength: isSoft ? 0.2 + 0.12 * share : 0.35 + 0.4 * share, sharpness: isSoft ? 0.6 : 0.5, length: 0)
        }
    }
}

/// Names the two ends of a shared transition, so a list and a detail screen can't disagree.
struct TransitionKey: Hashable, Sendable {
    enum Role: String, Sendable { case card, title, hero, chart, photo }
    let kind: String
    let id: UUID
    let role: Role
}

/// How much motion the phone and the athlete allow right now.
struct MotionBudgetPolicy: Equatable, Sendable {
    enum Heat: Int, Comparable, Sendable {
        case normal, warm, hot, critical
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    enum Level: Int, Comparable, Sendable {
        /// Changes appear at once or fade.
        case still
        case simple, full
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    var reduceMotion = false
    var lowPower = false
    var heat = Heat.normal
    /// Someone between sets needs the next field, not a transition.
    var inSession = false

    var level: Level {
        if reduceMotion || heat == .critical { return .still }
        return lowPower || heat >= .hot || inSession ? .simple : .full
    }

    var allowsShaders: Bool { level == .full && heat < .warm }
    var allowsParticles: Bool { level == .full }
    /// Frames a second worth asking for. The display decides what it gives.
    var framesPerSecond: ClosedRange<Double> { level == .full ? 80...120 : level == .simple ? 30...60 : 1...30 }
    /// Seconds. Feedback in a session stays under a fifth of a second.
    var longestTransition: Double { level == .still ? 0.15 : inSession ? 0.2 : level == .simple ? 0.3 : 0.6 }
    func allows(_ size: MilestoneEvent.Size) -> Bool { !inSession || size == .small }
}

/// When the screen may stay on. Only during a session on screen, and never for longer than it could last.
struct ScreenAwakePolicy: Equatable, Sendable {
    enum Reason: String, CaseIterable, Sendable { case workout, hangTimer, race, checklist }
    private(set) var reasons: [Reason: Date] = [:]
    static let longest: TimeInterval = 4 * 3_600

    mutating func begin(_ reason: Reason, at now: Date) { reasons[reason] = now }
    mutating func end(_ reason: Reason) { reasons[reason] = nil }

    func staysOn(now: Date, isActive: Bool, lowPower: Bool = false, allowed: Bool = true) -> Bool {
        // A hang timer needs the screen even in Low Power Mode, because the hands are busy.
        isActive && allowed && reasons.contains { now.timeIntervalSince($1) < Self.longest && (!lowPower || $0 == .hangTimer) }
    }
}

/// Limits a live value to a few updates a second. Drawing between them is the interface's job.
struct Throttle: Equatable, Sendable {
    let interval: TimeInterval
    private(set) var last: Date?
    init(perSecond: Double) { interval = 1 / max(perSecond, 0.1) }

    mutating func allows(_ now: Date) -> Bool {
        if let last, now >= last, now.timeIntervalSince(last) < interval - 0.0001 { return false }
        last = now
        return true
    }
}
