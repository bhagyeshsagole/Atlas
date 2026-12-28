import SwiftUI

/// Draws any dot picture. It is one drawing however many dots there are, and it costs nothing while nothing changes.
struct DotView: View {
    let picture: DotPicture
    /// The part to bring forward. The rest goes quieter.
    var focus: Int?
    /// Change it to send one wave from the middle to the edge.
    var wave = 0
    /// The first picture appears at once unless a page wants to watch it light up. Coming back to such a page sends a wave.
    var lightsUp = false

    @State private var motion = DotMotion()
    @State private var isMoving = false
    @State private var changes = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    private var allowsMotion: Bool { MotionBudgetPolicy.current(reduceMotion: reduceMotion).level != .still }

    var body: some View {
        let use = DisplayUse.now(differentiate), isStrong = contrast == .increased, isOnDark = Look.shared.tokens.isDark
        TimelineView(.animation(paused: !isMoving)) { line in
            Canvas { context, size in
                let now = isMoving ? line.date : Date.distantFuture
                DotPainter(use: use, isStrong: isStrong, isOnDark: isOnDark).draw(motion.picture.dots.isEmpty ? still : motion, at: now, in: &context, size: size)
            }
        }
        .aspectRatio(picture.ratio, contentMode: .fit)
        .onChange(of: picture) { _, next in show(next, animated: true) }
        .onChange(of: focus) { _, _ in show(picture, animated: true) }
        .onChange(of: wave) { _, _ in
            guard allowsMotion else { return }
            motion.startWave(at: .now)
            HapticPlayer.shared.follow(DotTouch.wave(isSoft: false))
            run()
        }
        .onAppear {
            if motion.picture.dots.isEmpty { show(picture, animated: lightsUp) } else if lightsUp, allowsMotion, !motion.isRunning(at: .now) {
                motion.startWave(at: .now)
                HapticPlayer.shared.follow(DotTouch.wave(isSoft: true))
                run()
            }
        }
        .task(id: changes) {
            guard isMoving else { return }
            let rest = motion.end.timeIntervalSinceNow
            if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
            if !Task.isCancelled { isMoving = false }
        }
    }

    /// The first frame, before the state exists.
    private var still: DotMotion {
        var motion = DotMotion()
        motion.show(lightsUp && allowsMotion ? picture.unlit : picture, focus: focus, at: .now, animated: false)
        return motion
    }

    private func show(_ next: DotPicture, animated: Bool) {
        let before = motion.picture
        motion.show(next, focus: focus, at: .now, animated: animated && allowsMotion)
        if animated { touch(from: before) }
        run()
    }

    /// Every change of the dots can be felt. Without motion it is a single tap.
    private func touch(from before: DotPicture) {
        guard allowsMotion else {
            if before != picture, before.dots.map(\.lit) != picture.dots.map(\.lit) { HapticPlayer.shared.follow(DotTouch.filling([0])) }
            return
        }
        HapticPlayer.shared.follow(motion.rises.isEmpty && motion.falls > 0 ? DotTouch.emptying : DotTouch.filling(motion.rises))
    }

    private func run() {
        isMoving = motion.isRunning(at: .now)
        changes += 1
    }
}
