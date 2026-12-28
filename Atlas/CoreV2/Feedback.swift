import CoreHaptics
import UIKit

/// Plays touch feedback by meaning.
@MainActor
final class HapticPlayer {
    static let shared = HapticPlayer()

    /// The athlete's choice. Timers still tap, because nobody looks at the phone during a hang.
    var isOn: Bool {
        get { UserDefaults.standard.object(forKey: "hapticsOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "hapticsOn") }
    }

    private var engine: CHHapticEngine?
    /// When the last moving dots began to tap.
    private var followed = Date.distantPast

    /// Starts the engine early, so the first tap of a countdown isn't late.
    func prepare() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics, engine == nil else { return }
        engine = try? CHHapticEngine()
        engine?.isAutoShutdownEnabled = true
        engine?.playsHapticsOnly = true
        // The system stops the engine for a call or in the background. The next tap makes a new one.
        engine?.stoppedHandler = { [weak self] _ in Task { @MainActor in self?.engine = nil } }
        engine?.resetHandler = { [weak self] in Task { @MainActor in self?.engine = nil } }
        try? engine?.start()
    }

    func play(_ cue: HapticCue) {
        guard isOn || cue.isEssential else { return }
        prepare()
        guard let engine, let pattern = try? CHHapticPattern(events: cue.beats.map(Self.event), parameters: []) else { return fallback(cue) }
        do {
            try engine.start()
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            self.engine = nil
            fallback(cue)
        }
    }

    /// Taps in step with moving dots. Several pictures can change at the same moment, and one of them is enough to feel.
    func follow(_ beats: [HapticCue.Beat]) {
        guard isOn, !beats.isEmpty, UIApplication.shared.applicationState == .active, Date.now.timeIntervalSince(followed) > 0.4 else { return }
        followed = .now
        prepare()
        guard let engine, let pattern = try? CHHapticPattern(events: beats.map(Self.event), parameters: []) else { return fallback(.tick) }
        do {
            try engine.start()
            try engine.makePlayer(with: pattern).start(atTime: CHHapticTimeImmediate)
        } catch {
            self.engine = nil
            fallback(.tick)
        }
    }

    private static func event(_ beat: HapticCue.Beat) -> CHHapticEvent {
        let parameters = [CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(beat.strength)), CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(beat.sharpness))]
        return beat.length > 0 ? CHHapticEvent(eventType: .hapticContinuous, parameters: parameters, relativeTime: beat.time, duration: beat.length)
            : CHHapticEvent(eventType: .hapticTransient, parameters: parameters, relativeTime: beat.time)
    }

    private func fallback(_ cue: HapticCue) {
        switch cue {
        case .success, .achievement: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning, .stop: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .tick: UISelectionFeedbackGenerator().selectionChanged()
        case .confirm, .plateOn, .plateOff, .countdown, .go: UIImpactFeedbackGenerator(style: cue == .go ? .heavy : .medium).impactOccurred()
        }
    }
}

/// Keeps the screen on during a workout, a timer or a race list, and lets it sleep again after them.
@MainActor
final class ScreenAwake {
    static let shared = ScreenAwake()

    var isAllowed: Bool {
        get { UserDefaults.standard.object(forKey: "keepScreenOn") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "keepScreenOn"); update() }
    }

    private var policy = ScreenAwakePolicy()
    private var check: Task<Void, Never>?

    func begin(_ reason: ScreenAwakePolicy.Reason) { policy.begin(reason, at: .now); update() }
    func end(_ reason: ScreenAwakePolicy.Reason) { policy.end(reason); update() }

    /// Also call it when the app becomes active or leaves the screen.
    func update() {
        let isOn = policy.staysOn(now: .now, isActive: UIApplication.shared.applicationState == .active, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, allowed: isAllowed)
        UIApplication.shared.isIdleTimerDisabled = isOn
        check?.cancel()
        // A session the athlete forgot to end must not drain the battery.
        if isOn { check = Task { [weak self] in try? await Task.sleep(for: .seconds(300)); if !Task.isCancelled { self?.update() } } }
    }
}

extension MotionBudgetPolicy {
    /// What this phone allows right now. Pass the environment's Reduce Motion value.
    @MainActor static func current(reduceMotion: Bool, inSession: Bool = false) -> MotionBudgetPolicy {
        let heat: Heat = switch ProcessInfo.processInfo.thermalState { case .nominal: .normal; case .fair: .warm; case .serious: .hot; default: .critical }
        return MotionBudgetPolicy(reduceMotion: reduceMotion, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, heat: heat, inSession: inSession)
    }
}
