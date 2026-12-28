import SwiftUI

struct ShowcasePage: View {
    private typealias Tune = ShowcaseTuning
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.accessibilityVoiceOverEnabled) private var spoken
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    @Environment(\.verticalSizeClass) private var height
    @State private var player: IntroPlayback
    private let replay: Bool
    private let exit: () -> Void
    private var manual: Bool { reduced || spoken }
    private var units: IntroUnits {
        IntroUnits(kg: UserPreferences.shared.weightUnit == "kg", miles: UserPreferences.shared.distanceUnit == "mi")
    }

    init(replay: Bool = false, launch: IntroLaunch = IntroLaunch(), exit: @escaping () -> Void) {
        self.replay = replay
        self.exit = exit
        _player = State(initialValue: IntroPlayback(launch: launch))
    }

    var body: some View {
        GeometryReader { box in
            let sideBySide = height == .compact || box.size.width > box.size.height
            VStack(spacing: 0) {
                header
                if sideBySide {
                    HStack(spacing: AtlasDesign.Space.group) {
                        deck
                        footer(compact: true)
                            .frame(width: min(AtlasDesign.Layout.formWidth, box.size.width * 0.47))
                    }.padding(.horizontal, AtlasDesign.Layout.gutter(for: width))
                } else {
                    deck
                    footer(compact: false)
                        .padding(.horizontal, AtlasDesign.Layout.gutter(for: width))
                }
            }.padding(.bottom, height == .compact ? 4 : 12)
        }
        .foregroundStyle(AtlasDesign.Ink.primary)
        .atlasRoom()
        .onChange(of: phase, initial: true) { _, next in
            player.configure(visible: next == .active, manual: manual)
        }
        .onChange(of: manual) { _, next in player.configure(visible: phase == .active, manual: next) }
        .onDisappear { player.configure(visible: false, manual: manual) }
        .onChange(of: player.selections) { _, _ in Haptics.selection() }
        .background { IntroClock(player: player) }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Group {
                if !manual {
                    Button(action: player.togglePause) {
                        Image(systemName: player.paused ? "play.fill" : "pause.fill")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel(player.paused ? "Play intro" : "Pause intro")
                    .accessibilityIdentifier("showcase.pause")
                } else { Color.clear.frame(height: 44).accessibilityHidden(true) }
            }.frame(width: 66)
            Spacer(minLength: 0)
            Text("Example").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
            Spacer(minLength: 0)
            Button(action: close) {
                Group {
                    if replay { Image(systemName: "xmark") } else { Text("Skip") }
                }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }.accessibilityIdentifier("showcase.skip")
                .accessibilityLabel(replay ? "Close intro" : "Skip")
                .frame(width: 66)
        }
        .font(AtlasDesign.TypeStyle.action).buttonStyle(.plain)
        .padding(.horizontal, 4).frame(maxWidth: 740, minHeight: 48)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var deck: some View {
        IntroDeck(player: player, units: units, manual: manual)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("showcase.card")
            .accessibilityLabel(units.description(player.card))
            .accessibilityValue("Example \(player.card.rawValue + 1) of \(IntroCard.allCases.count)")
            .accessibilityAdjustableAction { change in
                switch change {
                case .increment: player.step(1)
                case .decrement: player.step(-1)
                default: break
                }
            }
            .accessibilityAction(named: "Next example") { player.step(1) }
            .accessibilityAction(named: "Previous example") { player.step(-1) }
    }

    private func footer(compact: Bool) -> some View {
        VStack(spacing: compact ? 4 : 10) {
            if type.isAccessibilitySize || compact || type > .xLarge {
                ScrollView {
                    copy.padding(.vertical, 4)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: compact ? .infinity : type.isAccessibilitySize ? 183 : 158)
            } else {
                copy.fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                ForEach(IntroCard.allCases) { item in
                    PentagonShape().fill(AtlasDesign.Ink.primary.opacity(item == player.card ? 1 : contrast == .increased ? 0.55 : 0.25)).frame(width: 9, height: 9)
                }
            }.frame(height: compact ? 20 : 32).accessibilityHidden(true)
            Button(replay ? "Done" : "Continue", action: close)
                .buttonStyle(AtlasActionStyle(emphasis: .primary))
                .accessibilityIdentifier("showcase.continue")
        }
        .frame(maxWidth: AtlasDesign.Layout.formWidth)
        .opacity(manual ? 1 : 0.12 + 0.88 * Tune.ease((player.entrance / Tune.entrance - 0.32) / 0.68))
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: AtlasDesign.Space.tight) {
            Text(player.card.title).font(AtlasDesign.TypeStyle.masthead).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            // Every card has the same height, so the button stays where it is.
            Text(player.card.sentence).font(AtlasDesign.TypeStyle.prose).foregroundStyle(contrast == .increased ? AtlasDesign.Ink.primary : AtlasDesign.Ink.secondary)
                .lineLimit(type.isAccessibilitySize ? 40 : 4, reservesSpace: !type.isAccessibilitySize)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(manual ? nil : .smooth(duration: 0.24), value: player.card)
    }

    private func close() { player.leave(exit) }
}

private struct IntroClock: View {
    let player: IntroPlayback
    var body: some View {
        TimelineView(.animation(paused: !player.ticking)) { frame in
            Color.clear.onChange(of: frame.date) { _, date in player.tick(at: date.timeIntervalSinceReferenceDate) }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// One example at a time. The next one follows the finger from the side.
private struct IntroDeck: View {
    private typealias Tune = ShowcaseTuning
    let player: IntroPlayback
    let units: IntroUnits
    let manual: Bool
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { box in
            let width = max(1, min(Tune.maxWidth, box.size.width - 40, (box.size.height - 16) * Tune.width / Tune.height))
            ZStack {
                ForEach([-1, 0, 1], id: \.self) { side in
                    let place = Double(side) - player.offset, item = player.card.advanced(by: side)
                    if abs(place) < 1 {
                        IntroIllustration(card: item, units: units, clock: side == 0 ? player : nil, manual: manual)
                            .equatable()
                            .dynamicTypeSize(.large)
                            .scaleEffect(width / Tune.width)
                            .offset(x: manual ? 0 : place * box.size.width)
                            .opacity(1 - abs(place))
                            .id(item)
                    }
                }
            }
            .frame(width: box.size.width, height: box.size.height)
            .opacity(manual ? 1 : Tune.ease(player.entrance / Tune.entrance))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, value, _ in value = true }
                .onChanged { player.drag($0.translation.width / width) }
                .onEnded { gesture in
                    player.release(translation: gesture.translation.width / width,
                                   predicted: gesture.predictedEndTranslation.width / width,
                                   velocity: gesture.velocity.width / width)
                })
            .onChange(of: dragging) { _, active in if !active { player.cancelDrag() } }
        }.clipped()
    }
}
