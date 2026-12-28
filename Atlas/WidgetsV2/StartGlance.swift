import SwiftUI
import WidgetKit

/// Four kinds of training to start.
struct StartGlance: View {
    private let types = ["lift", "stretch", "climb", "run"]
    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow { cell(types[0]); cell(types[1]) }
            GridRow { cell(types[2]); cell(types[3]) }
        }
        .padding(12)
    }

    private func cell(_ type: String) -> some View {
        Link(destination: GlanceLink.url("workout/start?type=\(type)")) {
            VStack(spacing: 3) {
                GlanceBadge(role: .training, symbol: GlanceSport.symbol(type), size: 38)
                Text(GlanceSport.name(type)).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .accessibilityLabel("Start: \(GlanceSport.name(type))")
    }
}

/// The templates someone used last.
struct TemplatesGlance: View {
    let templates: [TemplateInfo]
    let size: GlanceSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if size != .medium {
                HStack(spacing: 8) { GlanceRing(size: 16); Text("Start a template").font(.headline) }.padding(.bottom, 10)
            }
            if templates.isEmpty {
                Spacer()
                Link(destination: GlanceLink.url("workout/start?type=lift")) { GlanceRow(role: .training, symbol: "plus", title: "No templates yet", detail: "Start a workout and save it as one.") }
                Spacer()
            } else {
                TemplateLines(templates: Array(templates.prefix(size == .medium ? 3 : 6)), badge: 30)
                if size != .medium { Spacer(minLength: 0) }
            }
        }
        .padding(16)
    }
}

/// Templates as rows that fill the height they get.
struct TemplateLines: View {
    let templates: [TemplateInfo]
    var badge: CGFloat = 28
    var showsCount = true

    var body: some View {
        VStack(spacing: 0) {
            ForEach(templates.indices, id: \.self) { index in
                if index > 0 { GlanceRule() }
                let template = templates[index]
                Link(destination: GlanceLink.template(template.id)) {
                    GlanceRow(role: .training, symbol: GlanceSport.symbol(template.workoutType), title: template.name,
                              value: showsCount && template.exerciseCount > 0 ? GlanceWords.count(template.exerciseCount, "exercise", "exercises") : nil, badge: badge)
                        .frame(minHeight: badge + 8, maxHeight: 50)
                }
                .accessibilityHint("Starts this template")
            }
        }
    }
}

/// One group of templates that the person chose.
struct GroupGlance: View {
    let group: WidgetTemplateGroupInfo?
    let size: GlanceSize
    @Environment(\.glance) private var style

    private var limit: Int { switch size { case .small: 2; case .medium: 3; case .large, .tall: 6 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let group {
                HStack(spacing: 6) {
                    Text(group.name).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    Text("\(group.templates.count)").font(.caption.monospacedDigit()).foregroundStyle(style.soft)
                        .accessibilityLabel(GlanceWords.count(group.templates.count, "template", "templates"))
                }
                .padding(.bottom, size == .small ? 4 : 6)
                if group.templates.isEmpty {
                    Spacer()
                    Text("This group is empty. Add templates in Atlas.").font(.subheadline)
                    Spacer()
                } else {
                    TemplateLines(templates: Array(group.templates.prefix(limit)), badge: size == .medium ? 24 : 28, showsCount: size != .small)
                    Spacer(minLength: 0)
                    if group.templates.count > limit, size == .large || size == .tall {
                        Text("\(group.templates.count - limit) more in Atlas").font(.caption2).foregroundStyle(style.soft)
                    }
                }
            } else {
                Spacer()
                GlanceBadge(role: .training, symbol: "folder.badge.plus", size: 34).padding(.bottom, 6)
                Text("No workout group yet. Make one under Templates in Atlas.").font(.subheadline).minimumScaleFactor(0.8)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(size == .small ? 14 : 16)
    }
}

/// What friends shared with me and I share back.
struct FriendsGlance: View {
    let activities: [SocialActivityInfo]
    let now: Date
    let size: GlanceSize
    @Environment(\.glance) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                GlanceRing(size: 16)
                Text("Friends").font(.headline)
                Spacer()
                Link(destination: GlanceLink.url("profile")) { Image(systemName: "hand.raised").font(.subheadline).foregroundStyle(style.soft).accessibilityLabel("What I share") }
            }
            .padding(.bottom, size == .medium ? 4 : 8)
            if activities.isEmpty {
                Spacer()
                Link(destination: GlanceLink.url("social/friend-requests")) {
                    GlanceRow(role: .goalStep, symbol: "person.2", title: "Nothing shared yet", detail: "You and a friend both choose what to share in Settings.", badge: 34)
                }
                Spacer()
            } else {
                let shown = Array(activities.prefix(size == .medium ? 3 : 7))
                ForEach(shown.indices, id: \.self) { index in
                    if index > 0 { GlanceRule() }
                    line(shown[index])
                }
                Spacer(minLength: 0)
            }
        }
        .padding(size == .medium ? 14 : 16)
    }

    private func line(_ activity: SocialActivityInfo) -> some View {
        let friend = activity.friendId.uuidString.lowercased()
        let place = activity.kind == "workout" ? activity.itemId.map { "social/friend-workout?friendId=\(friend)&workoutId=\($0.uuidString.lowercased())" } : nil
        let look: (DotRole, String) = switch activity.kind { case "meal": (.energy, "fork.knife"); case "sleep": (.sleep, "moon"); default: (.training, "dumbbell") }
        return Link(destination: GlanceLink.url(place ?? "social/friend-meal?friendId=\(friend)")) {
            HStack(spacing: 6) {
                GlanceRow(role: look.0, symbol: look.1, title: activity.friendName, detail: [activity.title, activity.detail].filter { !$0.isEmpty }.joined(separator: ", "), badge: size == .medium ? 24 : 30)
                Text(GlanceWords.moment(activity.occurredAt, now: now)).font(.caption2.monospacedDigit()).foregroundStyle(style.soft).lineLimit(1)
            }
            .frame(maxHeight: 46)
        }
    }
}
