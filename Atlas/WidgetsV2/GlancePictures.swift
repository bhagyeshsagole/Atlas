import SwiftUI

extension DotRole {
    /// From the names that `AthleteGlance.Day` uses.
    init?(glance name: String) {
        switch name {
        case "sleep": self = .sleep
        case "energy": self = .energy
        case "protein": self = .protein
        case "training": self = .training
        case "goalStep": self = .goalStep
        case "hrv": self = .hrv
        case "breathing": self = .breathing
        case "restingPulse", "sleepingPulse": self = .pulse
        default: return nil
        }
    }

    var glanceName: String {
        switch self {
        case .sleep: "Sleep"
        case .energy: "Energy"
        case .protein: "Protein"
        case .training: "Training"
        case .goalStep: "Goal step"
        case .hrv: "HRV"
        case .breathing: "Breathing"
        case .pulse: "Pulse"
        }
    }
}

extension DotPicture {
    /// The pentagon of the day. Without one, every dot stays open.
    static func glance(_ day: AthleteGlance.Day?, size: Int = 7, core: Int = 2, palette: DotPalette) -> DotPicture {
        let parts = (day?.corners ?? []).compactMap { corner in DotRole(glance: corner.name).map { Part($0, corner.share ?? 0) } }
        let signs = (day?.signs ?? []).compactMap { sign in DotRole(glance: sign.name).map { Part($0, sign.share) } }
        let open: [Part] = [.sleep, .energy, .protein, .training, .goalStep].map { Part($0, 0) }
        return pentagon(size: size, core: core, parts: parts.isEmpty ? open : parts, body: signs, signs: max(signs.count, 1), palette: palette)
    }

    /// The same without its middle, where a number goes.
    static func glanceRing(_ day: AthleteGlance.Day?, size: Int, core: Int, palette: DotPalette) -> DotPicture {
        var picture = glance(day, size: size, core: core, palette: palette)
        picture.dots.removeAll { $0.part >= bodyPart }
        return picture
    }

    /// One dot for each set: solid when it is done, open while it is planned.
    static func sets(done: Int, planned: Int, palette: DotPalette) -> DotPicture {
        let count = max(done, planned, 1), rows = 2
        return grid(columns: max(count, 6) * (rows + 1) - 1, rows: rows, palette: palette) { x, _ in
            guard x % (rows + 1) < rows, x / (rows + 1) < count else { return nil }
            return Cell(.training, lit: x / (rows + 1) < done ? 1 : 0)
        }
    }
}

/// Today's pentagon with a sentence for VoiceOver.
struct GlancePentagon: View {
    let day: AthleteGlance.Day?
    var size = 7
    var core = 2
    @Environment(\.glance) private var style

    var body: some View {
        GlanceDots(picture: .glance(day, size: size, core: core, palette: style.palette))
            .accessibilityElement()
            .accessibilityLabel("Your day")
            .accessibilityValue(day?.spoken ?? "Nothing loaded yet")
    }
}

extension AthleteGlance.Day {
    var spoken: String {
        corners.compactMap { corner in
            DotRole(glance: corner.name).map { role in
                "\(role.glanceName) " + (corner.isDone ? "done" : corner.isOver ? "above the target" : corner.share.map { "\(Int(($0 * 100).rounded())) percent" } ?? "not logged yet")
            }
        }
        .joined(separator: ", ")
    }

    /// The one sentence under the pentagon.
    var sentence: String {
        let done = corners.filter(\.isDone).count
        if isComplete { return "Your day is complete." }
        return done == 0 ? "No corner is done yet." : "\(done) of \(corners.count) corners done."
    }
}

extension WidgetSnapshot {
    /// Only while it describes this day.
    func today(at now: Date) -> AthleteGlance? { athlete.flatMap { $0.isCurrent(at: now) ? $0 : nil } }
    /// Weeks in a row with training. Nil while nobody knows it for this day.
    func streak(at now: Date) -> Int? { athlete == nil ? weeklyStreak : today(at: now)?.streakWeeks }
}
