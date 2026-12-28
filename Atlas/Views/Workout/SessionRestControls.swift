import SwiftUI

/// The rest between two sets: a row of dots that empties, and the seconds left.
struct SessionRestControls: View {
    let logger: WorkoutLoggerService
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let rest = logger.rest {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = rest.remaining(at: context.date)
                Group { if rest.isRunning(at: context.date) { countdown(rest, at: context.date) } else { start } }
                    .onChange(of: remaining) { old, new in
                        guard new < old, UIApplication.shared.applicationState == .active else { return }
                        if new == 0 && old <= 3 { HapticPlayer.shared.play(.go) }
                        if (1...3).contains(new) { HapticPlayer.shared.play(.countdown) }
                    }
            }
        } else {
            start
        }
    }

    private func countdown(_ rest: RestInterval, at date: Date) -> some View {
        let seconds = rest.remaining(at: date)
        return VStack(alignment: .leading, spacing: 10) {
            DotView(picture: .bar(1 - rest.progress(at: date), .training, dots: 30, rows: 2, palette: Look.shared.palette)).frame(maxWidth: .infinity).accessibilityHidden(true)
            let layout = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(seconds / 60):\(String(format: "%02d", seconds % 60))").font(.title2.weight(.light).monospacedDigit()).contentTransition(.numericText(countsDown: true)).accessibilityLabel("Rest, \(seconds) seconds left")
                    if let context = position { Text(context).font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    control("−15", "Subtract 15 seconds") { logger.adjustRest(by: -15) }
                    control("+15", "Add 15 seconds") { logger.adjustRest(by: 15) }
                    control("Skip", "Skip rest") { logger.skipRest() }
                }
                .fixedSize()
            }
        }
    }

    /// The set that was just logged and what follows.
    private var position: String? {
        guard logger.exercises.indices.contains(logger.currentExerciseIndex) else { return nil }
        let count = logger.exercises[logger.currentExerciseIndex].sets.filter(\.hasData).count
        guard count > 0 else { return nil }
        return "Rest after set \(count)" + (logger.nextMovement.map { ", then " + $0.name } ?? "")
    }

    private func control(_ title: String, _ label: String, perform: @escaping () -> Void) -> some View {
        Button(title, action: perform).buttonStyle(ChipStyle()).accessibilityLabel(label)
    }

    private var start: some View {
        Menu {
            ForEach([60, 90, 120, 180], id: \.self) { seconds in Button("\(seconds) seconds") { logger.startRest(seconds: seconds) } }
        } label: {
            Label("Start a rest", systemImage: "timer").font(.subheadline.weight(.medium)).frame(minHeight: 44)
        }
    }
}
