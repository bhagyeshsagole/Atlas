import AppIntents
import SwiftUI
import WidgetKit

struct WorkoutGroupEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Workout Group")
    static let defaultQuery = WorkoutGroupEntityQuery()

    let id: String
    let name: String
    let templateCount: Int

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(name)",
            subtitle: "\(templateCount) template\(templateCount == 1 ? "" : "s")"
        )
    }

    init(group: WidgetTemplateGroupInfo) {
        id = group.id.uuidString.lowercased()
        name = group.name
        templateCount = group.templates.count
    }
}

struct WorkoutGroupEntityQuery: EntityQuery {
    func entities(for identifiers: [WorkoutGroupEntity.ID]) async throws -> [WorkoutGroupEntity] {
        let requested = Set(identifiers)
        return Self.entities.filter { requested.contains($0.id) }
    }

    func suggestedEntities() async throws -> [WorkoutGroupEntity] {
        Self.entities
    }

    func defaultResult() async -> WorkoutGroupEntity? {
        Self.entities.first
    }

    private static var entities: [WorkoutGroupEntity] {
        (WidgetSnapshotStore.load()?.templateGroups ?? []).map(WorkoutGroupEntity.init(group:))
    }
}

struct WorkoutGroupWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Workout Group"
    static let description = IntentDescription("Choose one of your Atlas workout groups.")

    @Parameter(title: "Workout Group")
    var group: WorkoutGroupEntity?
}

struct WorkoutGroupEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let selectedGroupID: String?
}

struct WorkoutGroupTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WorkoutGroupEntry {
        let snapshot = WidgetSnapshot.placeholder
        return WorkoutGroupEntry(
            date: Date(),
            snapshot: snapshot,
            selectedGroupID: snapshot.templateGroups?.first?.id.uuidString.lowercased()
        )
    }

    func snapshot(for configuration: WorkoutGroupWidgetIntent, in context: Context) async -> WorkoutGroupEntry {
        makeEntry(configuration: configuration, snapshot: WidgetSnapshotStore.load()?.on(.now) ?? .placeholder)
    }

    func timeline(for configuration: WorkoutGroupWidgetIntent, in context: Context) async -> Timeline<WorkoutGroupEntry> {
        SnapshotTimeline.make { makeEntry(configuration: configuration, date: $0, snapshot: $1) }
    }

    private func makeEntry(
        configuration: WorkoutGroupWidgetIntent,
        date: Date = .now,
        snapshot: WidgetSnapshot?
    ) -> WorkoutGroupEntry {
        WorkoutGroupEntry(
            date: date,
            snapshot: snapshot,
            selectedGroupID: configuration.group?.id
        )
    }
}

struct WorkoutGroupWidget: Widget {
    let kind = "Atlas.WorkoutGroup.v1"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: WorkoutGroupWidgetIntent.self,
            provider: WorkoutGroupTimelineProvider()
        ) { entry in
            WorkoutGroupWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetTheme.statsBackdrop }
        }
        .configurationDisplayName("Workout Group")
        .description("Quick-start templates from a workout group you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

private struct WorkoutGroupWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WorkoutGroupEntry

    private var groups: [WidgetTemplateGroupInfo] {
        entry.snapshot?.templateGroups ?? []
    }

    private var selectedGroup: WidgetTemplateGroupInfo? {
        if let selectedGroupID = entry.selectedGroupID,
           let selected = groups.first(where: { $0.id.uuidString.lowercased() == selectedGroupID }) {
            return selected
        }
        return groups.first
    }

    private var rowLimit: Int {
        switch family {
        case .systemSmall: return 2
        case .systemMedium: return 3
        default: return 7
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: family == .systemSmall ? 8 : 10) {
            if let group = selectedGroup {
                header(group)
                if group.templates.isEmpty {
                    Spacer()
                    emptyState(
                        icon: "folder",
                        title: "Empty Group",
                        message: "Add templates in Atlas"
                    )
                    Spacer()
                } else {
                    VStack(spacing: family == .systemSmall ? 6 : 8) {
                        ForEach(group.templates.prefix(rowLimit)) { template in
                            WorkoutGroupTemplateRow(
                                template: template,
                                compact: family == .systemSmall
                            )
                        }
                    }
                    Spacer(minLength: 0)
                    if group.templates.count > rowLimit, family != .systemSmall {
                        Text("+\(group.templates.count - rowLimit) more in Atlas")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(WidgetTheme.warmGray)
                    }
                }
            } else {
                Spacer()
                emptyState(
                    icon: "folder.badge.plus",
                    title: "No Workout Group",
                    message: "Create one in Templates"
                )
                Spacer()
            }
        }
        .padding(family == .systemSmall ? 12 : 16)
    }

    private func header(_ group: WidgetTemplateGroupInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "folder.fill")
                .font(.system(size: family == .systemSmall ? 13 : 15, weight: .semibold))
                .foregroundStyle(WidgetTheme.cream)
                .widgetAccentable()
            Text(group.name)
                .font(.system(size: family == .systemSmall ? 14 : 17, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(group.templates.count)")
                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(WidgetTheme.warmGray)
        }
    }

    private func emptyState(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(WidgetTheme.cream)
                .widgetAccentable()
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetTheme.cream)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 9, weight: .medium, design: .rounded))
                .foregroundStyle(WidgetTheme.warmGray)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct WorkoutGroupTemplateRow: View {
    let template: TemplateInfo
    let compact: Bool

    var body: some View {
        Link(destination: URL(string: "atlas://workout/start-template?id=\(template.id.uuidString.lowercased())")!) {
            HStack(spacing: compact ? 7 : 10) {
                Image(systemName: WidgetTheme.workoutMeta(for: template.workoutType).icon)
                    .font(.system(size: compact ? 11 : 13, weight: .semibold))
                    .foregroundStyle(WidgetTheme.cream)
                    .frame(width: compact ? 22 : 28, height: compact ? 22 : 28)
                    .background(WidgetTheme.cream.opacity(0.12), in: Circle())
                    .widgetAccentable()
                Text(template.name)
                    .font(.system(size: compact ? 10 : 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetTheme.cream)
                    .lineLimit(1)
                Spacer(minLength: 3)
                if !compact {
                    Text("\(template.exerciseCount)")
                        .font(.system(size: 9, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(WidgetTheme.warmGray)
                }
                Image(systemName: "play.fill")
                    .font(.system(size: compact ? 8 : 9, weight: .bold))
                    .foregroundStyle(WidgetTheme.cream)
            }
            .padding(.horizontal, compact ? 7 : 9)
            .padding(.vertical, compact ? 6 : 7)
            .background(WidgetTheme.cream.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
    }
}
