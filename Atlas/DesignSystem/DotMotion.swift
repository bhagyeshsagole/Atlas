import Foundation

/// The way from one state of a picture to the next, as a function of time. Nothing is stored per frame, so a change can interrupt another at any moment.
struct DotMotion: Sendable {
    struct Level: Equatable, Sendable { var lit = 0.0, hint = 0.0, flash = 0.0, dim = 1.0 }

    /// How long a new dot takes, and how long all of them may take together.
    private static let rise = 0.24, spread = 0.7, flash = 0.5, waveStep = 0.75, waveWidth = 0.42

    private(set) var picture = DotPicture.empty
    private(set) var start = Date.distantPast
    private(set) var end = Date.distantPast
    private var from: [Level] = []
    private var delay: [Double] = []
    private var isStill = true
    private var focus: Int?
    private var wave: Date?
    /// A picture that grew starts at this scale of the new one.
    private var zoom = 1.0
    /// When each new dot of the last change lights up, in seconds from its start.
    private(set) var rises: [Double] = []
    /// Dots of the last change that went out.
    private(set) var falls = 0

    /// `focus` is the part to bring forward. Parts of the body count as one.
    private static func dim(_ dot: DotPicture.Dot, _ focus: Int?) -> Double {
        guard let focus else { return 1 }
        let isSame = focus >= DotPicture.bodyPart ? dot.part >= DotPicture.bodyPart : dot.part == focus
        return isSame ? 1 : 0.55
    }

    mutating func show(_ next: DotPicture, focus: Int? = nil, at now: Date, animated: Bool) {
        let isSameShape = next.dots.count == picture.dots.count && next.width == picture.width && next.height == picture.height
        let old = isSameShape ? picture.dots.indices.map { level($0, at: now) } : nil
        zoom = animated && !isSameShape && picture.dots.count > 1 && next.width > picture.width ? next.width / picture.width : 1
        self.focus = focus
        from = old ?? Array(repeating: Level(), count: next.dots.count)
        delay = Array(repeating: 0, count: next.dots.count)
        picture = next
        start = now
        isStill = !animated
        (rises, falls) = ([], 0)
        guard animated else { end = max(wave.map { $0.addingTimeInterval(Self.waveStep + Self.waveWidth) } ?? now, now); return }
        // Only dots that light up take turns. Everything else changes together.
        let fresh = next.dots.indices.filter { next.dots[$0].lit > 0.02 && from[$0].lit < 0.02 }.sorted { next.dots[$0].order < next.dots[$1].order }
        let total = min(Self.spread, Double(fresh.count) * 0.03)
        for (turn, index) in fresh.enumerated() { delay[index] = total * Double(turn) / Double(max(fresh.count, 1)) }
        rises = fresh.map { delay[$0] }
        falls = next.dots.indices.count { next.dots[$0].lit < 0.02 && from[$0].lit > 0.5 }
        end = max(now.addingTimeInterval(total + Self.rise + Self.flash), wave?.addingTimeInterval(Self.waveStep + Self.waveWidth) ?? now)
    }

    /// One wave from the middle to the edge.
    mutating func startWave(at now: Date) {
        wave = now
        end = max(end, now.addingTimeInterval(Self.waveStep + Self.waveWidth))
    }

    func isRunning(at now: Date) -> Bool { now < end }

    func scale(at now: Date) -> Double {
        guard zoom != 1 else { return 1 }
        let share = min(max(now.timeIntervalSince(start) / 0.5, 0), 1)
        return 1 + (zoom - 1) * pow(1 - share, 3)
    }

    func level(_ index: Int, at now: Date) -> Level {
        let dot = picture.dots[index], dim = Self.dim(dot, focus)
        var level = Level(lit: dot.lit, hint: dot.hint, flash: 0, dim: dim)
        if !isStill, from.indices.contains(index) {
            let old = from[index], passed = now.timeIntervalSince(start), own = passed - delay[index]
            func ease(_ time: Double, _ length: Double) -> Double { let share = min(max(time / length, 0), 1); return 1 - pow(1 - share, 3) }
            level.lit = old.lit + (dot.lit - old.lit) * ease(own, Self.rise)
            level.hint = old.hint + (dot.hint - old.hint) * ease(passed, 0.3)
            level.dim = old.dim + (dim - old.dim) * ease(passed, 0.25)
            if dot.lit > 0.5, old.lit < 0.5, own > 0 { level.flash = max(0, 1 - own / Self.flash) }
        }
        if let wave {
            let place = (now.timeIntervalSince(wave) - dot.reach * Self.waveStep) / Self.waveWidth
            if place > 0, place < 1 { level.flash = max(level.flash, sin(.pi * place) * 0.9) }
        }
        return level
    }
}
