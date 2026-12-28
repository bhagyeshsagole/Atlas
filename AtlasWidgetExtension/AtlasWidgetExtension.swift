import ActivityKit
import SwiftUI
import WidgetKit

@main
struct AtlasWidgetBundle: WidgetBundle {
    var body: some Widget {
        WorkoutLiveActivityWidget()

        RecoveryAccessory()
        WaterControl()
        HangControl()
        StreakWidget()
        QuickStartWidget()
        WorkoutGroupWidget()
        NutritionWidget()
        TemplateQuickStartWidget()
        DailyAthleteProfileWidget()
        WeeklyAthleteProfileWidget()
        SocialActivityWidget()

        if #available(iOS 27.0, *) {
            TodayExtraLargeWidget()
            ThisWeekExtraLargeWidget()
        }
    }
}

struct WorkoutLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            SessionLockScreen(session: LiveSession(context)).widgetURL(URL(string: "atlas://workout/resume"))
        } dynamicIsland: { context in
            let session = LiveSession(context), colors = context.state.colors
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    GlanceSurface(colors: colors, isOnBlack: true) {
                        HStack(spacing: 6) { GlanceRing(size: 15); Text(session.name).font(.subheadline.weight(.medium)).lineLimit(1) }.padding(.leading, 4)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    GlanceSurface(colors: colors, isOnBlack: true) { SessionElapsed(startedAt: session.startedAt).font(.subheadline).padding(.trailing, 4) }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    GlanceSurface(colors: colors, isOnBlack: true) {
                        Group { if session.isRun { LiveRun(session: session) } else if session.isClimb, session.timer == nil { LiveClimb(session: session) } else { LiveLift(session: session) } }
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                            .padding(.horizontal, 4)
                    }
                }
            } compactLeading: {
                GlanceSurface(colors: colors, isOnBlack: true) { IslandLeading(session: session) }
            } compactTrailing: {
                GlanceSurface(colors: colors, isOnBlack: true) { IslandTrailing(session: session) }
            } minimal: {
                GlanceSurface(colors: colors, isOnBlack: true) { IslandMinimal(session: session) }
            }
            .widgetURL(URL(string: "atlas://workout/resume"))
            .keylineTint(DotPalette(colors: colors.flatMap(ColorSet.init) ?? .oceanCoral).tone(.training).color)
        }
    }
}

extension LiveSession {
    init(_ context: ActivityViewContext<WorkoutActivityAttributes>) {
        self.init(name: context.attributes.workoutName, startedAt: context.attributes.startTime, state: context.state, isStale: context.isStale)
    }
}
