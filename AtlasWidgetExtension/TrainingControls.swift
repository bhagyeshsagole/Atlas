import AppIntents
import SwiftUI
import WidgetKit

struct WaterControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Atlas.Water") {
            ControlWidgetButton(action: OpenAtlasTool(.water)) {
                Label("Log water", systemImage: "drop")
            }
        }.displayName("Log water").description("Open the water log to enter an amount.")
    }
}

struct HangControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Atlas.Hangboard") {
            ControlWidgetButton(action: OpenAtlasTool(.hangboard)) {
                Label("Hang timer", systemImage: "figure.climbing")
            }
        }.displayName("Hang timer").description("Open the hang timer in Atlas.")
    }
}

struct RecoveryAccessory: Widget {
    let kind = "Atlas.Recovery.Accessory"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AtlasSnapshotProvider()) { entry in
            RecoveryAccessoryView(entry: entry)
                .widgetURL(URL(string: "atlas://go/recovery"))
                .containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Recovery")
        .description("Your day as a pentagon, with the recovery estimate and training load.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular])
    }
}

private struct RecoveryAccessoryView: View {
    let entry: AtlasSnapshotEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        GlanceSurface(colors: entry.snapshot?.athlete?.colors, isOnBlack: true) {
            TrainingGlanceView(glance: entry.snapshot?.athlete, date: entry.date,
                               size: family == .accessoryCircular ? .circular : family == .accessoryInline ? .inline : .lock)
        }
    }
}
