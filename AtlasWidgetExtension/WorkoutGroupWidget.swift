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

    /// The chosen group, or the first one until someone chooses.
    var group: WidgetTemplateGroupInfo? {
        let groups = snapshot?.templateGroups ?? []
        return selectedGroupID.flatMap { id in groups.first { $0.id.uuidString.lowercased() == id } } ?? groups.first
    }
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
        makeEntry(configuration: configuration, snapshot: WidgetSnapshotStore.load()?.on(.now) ?? (context.isPreview ? .placeholder : nil))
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
            SnapshotFrame(snapshot: entry.snapshot) { GroupGlance(group: entry.group, size: $0) }
        }
        .configurationDisplayName("Workout group")
        .description("Start a template from a group you choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}
