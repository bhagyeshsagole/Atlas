import Foundation
import WidgetKit

/// Every widget shows the saved snapshot now and again at midnight, when "today" changes.
/// The app reloads the widgets when it saves new data, so nothing needs to ask more often.
enum SnapshotTimeline {
    static func make<Entry: TimelineEntry>(now: Date = .now, _ entry: (Date, WidgetSnapshot?) -> Entry) -> Timeline<Entry> {
        let saved = WidgetSnapshotStore.load()
        let dates = TimelinePolicy(calendar: .current).dates(from: now)
        return Timeline(entries: dates.map { entry($0, saved?.on($0)) }, policy: .atEnd)
    }
}
