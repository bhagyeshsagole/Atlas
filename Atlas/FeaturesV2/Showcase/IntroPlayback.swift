import SwiftUI

/// All time is active, visible time. The scene and gestures reset the clock's baseline.
@MainActor @Observable final class IntroPlayback {
    private typealias Tune = ShowcaseTuning
    private(set) var card: IntroCard
    private(set) var elapsed: Double
    private(set) var entrance: Double
    private(set) var offset = 0.0
    private(set) var paused: Bool
    private(set) var manual = false
    private(set) var finished = false
    private(set) var touching = false
    private(set) var visible = false
    private(set) var selections = 0
    private var last: Double?
    private var delay = 0.0
    private var origin = 0.0
    private var flight: Flight?
    private struct Flight {
        let from: Double
        let target: Int
        let speed: Double
        let swipe: Bool
        var age = 0.0
    }

    init(launch: IntroLaunch = IntroLaunch()) {
        card = launch.card
        elapsed = launch.frozen ?? 0
        paused = launch.frozen != nil
        entrance = launch.frozen != nil ? Tune.entrance : 0
    }

    var ticking: Bool {
        visible && !finished && !touching && (flight != nil || (!paused && !manual))
    }

    func configure(visible: Bool, manual: Bool) {
        last = nil
        if !visible || self.manual != manual {
            touching = false
            offset = 0
            flight = nil
        }
        self.visible = visible
        self.manual = manual
        if manual { elapsed = Tune.end; entrance = Tune.entrance }
    }

    func togglePause() {
        if !manual && !finished {
            paused.toggle()
            last = nil
            if paused, flight?.swipe == false { flight = nil }
        }
    }

    func tick(at now: Double) {
        guard ticking else { last = nil; return }
        defer { last = now }
        guard let last, now > last else { return }
        let dt = now - last
        if var turn = flight {
            turn.age += dt
            let duration = manual ? Tune.dissolve : Tune.turn
            let t = min(turn.age / duration, 1)
            let target = Double(turn.target)
            if t >= 1 {
                if turn.target != 0 {
                    card = card.advanced(by: turn.target)
                    elapsed = manual ? Tune.end : 0
                    delay = turn.swipe ? Tune.afterTouch : 0
                    if turn.swipe && !manual { selections += 1 }
                }
                offset = 0
                flight = nil
            } else {
                // Critically damped return, including the drag's release velocity.
                let distance = turn.from - target
                let spring = (distance + (Tune.damping * distance + turn.speed * duration) * t) * exp(-Tune.damping * t)
                offset = manual ? target * Tune.ease(t) : target + spring * (1 - pow(t, 4))
                flight = turn
            }
        } else if abs(offset) > 0.0001 {
            startTurn(offset < 0 ? -1 : 1, swipe: false)
        } else if entrance < Tune.entrance {
            entrance = min(Tune.entrance, entrance + dt)
        } else {
            if elapsed < Tune.interval { elapsed = min(Tune.interval, elapsed + dt) }
            if delay > 0 { delay = max(0, delay - dt) }
            if elapsed >= Tune.interval && delay == 0 { startTurn(1, swipe: false) }
        }
    }

    func drag(_ translation: Double) {
        guard !finished, visible else { return }
        if !touching {
            last = nil
            touching = true
            origin = offset
            flight = nil
            entrance = Tune.entrance
        }
        if !manual { offset = min(1, max(-1, origin - translation)) }
    }

    func release(translation: Double, predicted: Double, velocity: Double) {
        guard touching else { return }
        touching = false
        let end = origin - predicted
        let actual = origin - translation
        let score = abs(end) >= Tune.threshold ? end : (actual * end >= 0 ? actual : 0)
        if abs(score) >= Tune.threshold {
            startTurn(score > 0 ? 1 : -1, swipe: true, speed: -velocity)
        } else if manual || abs(offset) < 0.0001 {
            offset = 0
        } else {
            startTurn(0, swipe: true, speed: -velocity)
        }
        last = nil
    }

    func cancelDrag() {
        guard touching else { return }
        touching = false
        startTurn(0, swipe: true)
    }

    func step(_ direction: Int) {
        guard !finished && !touching && visible && direction != 0 else { return }
        startTurn(direction > 0 ? 1 : -1, swipe: true)
    }

    private func startTurn(_ direction: Int, swipe: Bool, speed: Double = 0) {
        last = nil
        let bounded = min(4, max(-4, speed))
        flight = Flight(from: offset, target: direction, speed: bounded, swipe: swipe)
    }

    func leave(_ completion: () -> Void) {
        guard !finished else { return }
        finished = true
        flight = nil
        completion()
    }
}
