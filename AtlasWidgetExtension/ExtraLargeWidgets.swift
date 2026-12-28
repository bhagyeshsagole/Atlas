import AppIntents
import SwiftUI
import WidgetKit

// MARK: - iOS 27 Today configuration

@available(iOS 27.0, *)
struct TodayExtraLargeIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Today Extra Large"
    static let description = IntentDescription("Choose two workout groups to open from your Today widget.")

    @Parameter(title: "First Workout Group")
    var firstWorkoutGroup: WorkoutGroupEntity?

    @Parameter(title: "Second Workout Group")
    var secondWorkoutGroup: WorkoutGroupEntity?
}

@available(iOS 27.0, *)
struct TodayExtraLargeEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let firstWorkoutGroupID: String?
    let secondWorkoutGroupID: String?

    /// The chosen groups, or the first two until someone chooses.
    var groups: [WidgetTemplateGroupInfo?] {
        let all = snapshot?.templateGroups ?? []
        func chosen(_ id: String?) -> WidgetTemplateGroupInfo? { id.flatMap { id in all.first { $0.id.uuidString.lowercased() == id } } }
        return [chosen(firstWorkoutGroupID) ?? all.first, chosen(secondWorkoutGroupID) ?? all.dropFirst().first]
    }
}

@available(iOS 27.0, *)
struct TodayExtraLargeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TodayExtraLargeEntry {
        makeEntry(configuration: TodayExtraLargeIntent(), snapshot: .placeholder)
    }

    func snapshot(for configuration: TodayExtraLargeIntent, in context: Context) async -> TodayExtraLargeEntry {
        makeEntry(configuration: configuration, snapshot: WidgetSnapshotStore.load()?.on(.now) ?? (context.isPreview ? .placeholder : nil))
    }

    func timeline(for configuration: TodayExtraLargeIntent, in context: Context) async -> Timeline<TodayExtraLargeEntry> {
        SnapshotTimeline.make { makeEntry(configuration: configuration, date: $0, snapshot: $1) }
    }

    private func makeEntry(
        configuration: TodayExtraLargeIntent,
        date: Date = .now,
        snapshot: WidgetSnapshot?
    ) -> TodayExtraLargeEntry {
        TodayExtraLargeEntry(
            date: date,
            snapshot: snapshot,
            firstWorkoutGroupID: configuration.firstWorkoutGroup?.id,
            secondWorkoutGroupID: configuration.secondWorkoutGroup?.id
        )
    }
}

// MARK: - iOS 27 widgets

@available(iOS 27.0, *)
struct TodayExtraLargeWidget: Widget {
    let kind = "Atlas.Today.ExtraLargePortrait.v1"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: TodayExtraLargeIntent.self,
            provider: TodayExtraLargeProvider()
        ) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { _ in
                if let snapshot = entry.snapshot { TodayGlance(snapshot: snapshot, now: entry.date, size: .tall, groups: entry.groups) }
            }
        }
        .configurationDisplayName("Today, extra large")
        .description("Your day as a pentagon, with food, your last workout and two workout groups.")
        .supportedFamilies([.systemExtraLargePortrait])
        .contentMarginsDisabled()
    }
}

@available(iOS 27.0, *)
struct ThisWeekExtraLargeWidget: Widget {
    let kind = "Atlas.ThisWeek.ExtraLargePortrait.v1"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            SnapshotFrame(snapshot: entry.snapshot) { _ in
                if let snapshot = entry.snapshot { WeekGlance(snapshot: snapshot, now: entry.date, size: .tall) }
            }
        }
        .configurationDisplayName("This week, extra large")
        .description("Training, recovery and food from Monday to Sunday.")
        .supportedFamilies([.systemExtraLargePortrait])
        .contentMarginsDisabled()
    }
}
