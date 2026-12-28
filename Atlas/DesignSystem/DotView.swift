import SwiftUI

/// Draws any dot picture. It is one drawing however many dots there are, and it costs nothing while nothing changes.
struct DotView: View {
    let picture: DotPicture
    /// The part to bring forward. The rest goes quieter.
    var focus: Int?
    /// Change it to send one wave from the middle to the edge.
    var wave = 0
    /// The first picture appears at once unless a page wants to watch it light up.
    var lightsUp = false

    @State private var motion = DotMotion()
    @State private var isMoving = false
    @State private var changes = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast

    private var allowsMotion: Bool { MotionBudgetPolicy.current(reduceMotion: reduceMotion).level != .still }

    var body: some View {
        let use = DisplayUse.now(differentiate), isStrong = contrast == .increased
        TimelineView(.animation(paused: !isMoving)) { line in
            Canvas { context, size in
                let now = isMoving ? line.date : Date.distantFuture
                DotPainter(use: use, isStrong: isStrong).draw(motion.picture.dots.isEmpty ? still : motion, at: now, in: &context, size: size)
            }
        }
        .aspectRatio(picture.ratio, contentMode: .fit)
        .onChange(of: picture) { _, next in show(next, animated: true) }
        .onChange(of: focus) { _, _ in show(picture, animated: true) }
        .onChange(of: wave) { _, _ in
            guard allowsMotion else { return }
            motion.startWave(at: .now)
            run()
        }
        .onAppear { if motion.picture.dots.isEmpty { show(picture, animated: lightsUp) } }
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
        motion.show(next, focus: focus, at: .now, animated: animated && allowsMotion)
        run()
    }

    private func run() {
        isMoving = motion.isRunning(at: .now)
        changes += 1
    }
}
