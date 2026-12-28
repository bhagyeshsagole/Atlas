import SwiftUI

/// Puts dots on a drawing. Widgets and pictures to share use it as well.
struct DotPainter {
    var use = DisplayUse.color
    /// Increase Contrast: lit dots get deeper, or lighter on a dark background.
    var isStrong = false
    /// On black, such as the Dynamic Island.
    var isOnBlack = false
    /// On a dark background of the app.
    var isOnDark = false
    private static let radius = 0.43

    func draw(_ motion: DotMotion, at now: Date, in context: inout GraphicsContext, size: CGSize) {
        let picture = motion.picture
        guard !picture.dots.isEmpty else { return }
        let isOnBlack = self.isOnBlack || isOnDark
        let step = min(size.width / picture.width, size.height / picture.height) * motion.scale(at: now)
        let left = (size.width - picture.width * step) / 2, top = (size.height - picture.height * step) / 2
        // All faint dots share one path, because most of them look the same.
        var faint: [Double: Path] = [:]
        var lit: [(Path, Color, Double)] = []
        lit.reserveCapacity(picture.dots.count)
        for index in picture.dots.indices {
            let dot = picture.dots[index], level = motion.level(index, at: now)
            let x = left + dot.x * step, y = top + dot.y * step
            func circle(_ share: Double) -> Path { Path(ellipseIn: CGRect(x: x - share * step, y: y - share * step, width: 2 * share * step, height: 2 * share * step)) }
            let grown = Self.radius + 0.07 * level.flash
            if use.usesForm {
                let isOn = level.lit > 0.5
                var tone = use == .gray ? dot.tone.darkened(to: dot.gray) : dot.tone.mixed(with: .ink, 0.2)
                if isOnBlack { tone = dot.tone.mixed(with: .white, 0.5) }
                // The same two steps as on a light background, turned around.
                if isOnDark, use == .gray { tone = Tone.white.darkened(to: 1 - 0.9 * dot.gray) }
                if isOn {
                    if dot.isBody {
                        lit.append((circle(0.31).strokedPath(StrokeStyle(lineWidth: 0.24 * step)), tone.color, level.dim))
                    } else {
                        lit.append((circle(grown), tone.color, level.dim))
                    }
                } else if level.hint > 0.5, dot.isBody {
                    lit.append((circle(0.33).strokedPath(StrokeStyle(lineWidth: 0.1 * step)), tone.color, 0.55 * level.dim))
                } else {
                    faint[level.hint > 0.5 ? 0.45 : 0.3, default: Path()].addPath(circle(level.hint > 0.5 ? 0.25 : 0.15))
                }
                continue
            }
            var tone = isStrong ? dot.tone.mixed(with: isOnBlack ? .white : .ink, 0.3) : dot.tone
            if level.lit < 1 {
                faint[0.13, default: Path()].addPath(circle(grown))
                let tint = 0.04 + 0.4 * level.hint
                if level.hint > 0.02 { lit.append((circle(grown), tone.color, tint * level.dim * (1 - level.lit))) }
            }
            if level.lit > 0.01 {
                if level.flash > 0 { tone = tone.mixed(with: .white, level.flash * 0.7) }
                lit.append((circle(grown), tone.color, level.lit * level.dim))
            }
        }
        let off = isOnBlack ? Color.white : Color(.sRGB, red: 34 / 255, green: 54 / 255, blue: 68 / 255)
        for (strength, path) in faint { context.fill(path, with: .color(off.opacity(isOnBlack ? strength + 0.05 : strength))) }
        for (path, color, strength) in lit { context.fill(path, with: .color(color.opacity(strength))) }
    }
}

extension DotPicture {
    /// A drawing that never moves, for widgets, small pictures in lists and images to share.
    struct Still: View {
        let picture: DotPicture
        var use = DisplayUse.color
        var isOnBlack = false
        var isOnDark = false
        var body: some View {
            Canvas { context, size in
                var motion = DotMotion()
                motion.show(picture, at: .distantPast, animated: false)
                DotPainter(use: use, isOnBlack: isOnBlack, isOnDark: isOnDark).draw(motion, at: .distantFuture, in: &context, size: size)
            }
            .aspectRatio(picture.ratio, contentMode: .fit)
        }
    }
}
