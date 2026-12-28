import SwiftUI
import WidgetKit

/// Recovery and load in a few words, for the Lock Screen and the top of the widgets.
struct TrainingGlanceView: View {
    enum Size { case today, week, extended, lock, circular, inline }
    let glance: AthleteGlance?
    let date: Date
    let size: Size
    @Environment(\.glance) private var style

    static func actionName(_ url: URL) -> String? {
        guard url.scheme == "atlas" else { return nil }
        switch (url.host, url.path) {
        case ("workout", "/resume"): return "Resume session"
        case ("workout", "/start"):
            switch URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "type" })?.value {
            case "lift": return "Start lifting"
            case "climb": return "Start climbing"
            case "run": return "Start run"
            default: return nil
            }
        case ("nutrition", "/log"): return "Log meal"
        case ("go", "/log/water"): return "Log water"
        case ("go", "/log/caffeine"): return "Log caffeine"
        case ("go", "/log/weight"): return "Log weight"
        case ("go", "/hangboard"): return "Hang timer"
        case ("go", "/journal"): return "Open journal"
        case ("go", "/checklist"): return "Race checklist"
        default: return nil
        }
    }

    private var current: AthleteGlance? { glance.flatMap { $0.isCurrent(at: date) ? $0 : nil } }

    var headline: String {
        guard glance != nil else { return "Open Atlas" }
        guard let glance = current else { return "Update in Atlas" }
        if size == .week { return loadLabel ?? "View training" }
        if let score = glance.recovery?.score { return "Recovery \(score)" }
        if let days = glance.recoveryDaysToGo, days > 0 { return days == 1 ? "Recovery in 1 day" : "Recovery in \(days) days" }
        return "View recovery"
    }

    var loadLabel: String? {
        switch current?.load {
        case "lighter": "Lighter week"
        case "usual": "Usual load"
        case "higher": "Higher load"
        case "muchHigher": "Much higher load"
        default: nil
        }
    }

    var body: some View {
        Group {
            switch size {
            case .circular: circular
            case .inline: Text(headline)
            case .lock: lock
            default: lines
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .privacySensitive()
    }

    /// The day as a ring of dots with the score in its middle.
    private var circular: some View {
        ZStack {
            GlanceDots(picture: .glanceRing(current?.day, size: 6, core: 3, palette: style.palette))
            if let score = current?.recovery?.score {
                Text(score.formatted()).font(.system(.headline, weight: .semibold).monospacedDigit()).offset(y: 1)
            } else {
                Image(systemName: "bed.double").font(.caption)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headline)
        .accessibilityValue(current?.day?.spoken ?? "")
    }

    private var lock: some View {
        HStack(spacing: 8) {
            GlancePentagon(day: current?.day, size: 5, core: 1).frame(maxWidth: 56)
            VStack(alignment: .leading, spacing: 1) {
                Text(headline).font(.headline).widgetAccentable()
                if let loadLabel { Text(loadLabel).font(.caption) }
                if let day = current?.day { Text("\(day.corners.filter(\.isDone).count) of \(day.corners.count) corners").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Link(headline, destination: GlanceLink.url(size == .week ? "go/timeline" : "go/recovery"))
                Spacer(minLength: 0)
                if let action = current?.actions.first, let name = Self.actionName(action) {
                    Link(name, destination: action).foregroundStyle(style.words(.goalStep))
                }
            }
            .font(.subheadline.weight(.medium))
            if size == .extended, let glance = current { more(glance) }
        }
    }

    @ViewBuilder private func more(_ glance: AthleteGlance) -> some View {
        Group {
            HStack(spacing: 14) {
                if let loadLabel { Link(loadLabel, destination: GlanceLink.url("go/timeline")) }
                if let muscle = glance.muscles.first { Link("\(muscle.name.capitalized) \(muscle.rested)% rested", destination: GlanceLink.url("go/strength")) }
            }
            if let race = glance.race { Link("\(race.name), \(race.day.formatted(date: .abbreviated, time: .omitted))", destination: GlanceLink.url("go/race?id=\(race.id.uuidString.lowercased())")) }
            if glance.waterMl != nil || glance.caffeineMg != nil {
                HStack(spacing: 14) {
                    if let water = glance.waterMl { Link("Water \(Int(water.rounded())) ml", destination: GlanceLink.url("go/log/water")) }
                    if let caffeine = glance.caffeineMg { Link("Caffeine \(Int(caffeine.rounded())) mg", destination: GlanceLink.url("go/log/caffeine")) }
                }
            }
        }
        .font(.caption)
        .foregroundStyle(style.soft)
    }
}
