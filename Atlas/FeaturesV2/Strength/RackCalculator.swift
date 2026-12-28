import SwiftUI

struct RackCalculator: View {
    let store: StrengthStore
    var kg: Double?
    var previous: Double?
    var apply: ((Double) -> Void)?
    @State private var target = ""
    @State private var loaded: [Double] = []
    @State private var sides = 2
    @State private var difference: Double?
    @State private var message: String?
    @State private var snap = 0
    @State private var collar = CGPoint.zero
    @FocusState private var typing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.dismiss) private var dismiss

    private var gym: GymProfile { store.gym }
    private var rack: PlateRack { gym.rack }
    private var total: Double {
        PlateLoad.total(of: loaded, unit: rack.unit, bar: gym.bar, sides: sides)
    }
    private var last: [Double] {
        previous.flatMap { solve($0, on: [])?.plates } ?? []
    }

    var body: some View {
        AtlasPage(spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Button { typing = true } label: { Figure(value: total.formatted(.number.precision(.fractionLength(0...2))), note: rack.unit.rawValue).contentTransition(.numericText(value: total)) }
                    .buttonStyle(PressStyle()).accessibilityHint("Enter a target weight")
                Text("\(gym.name), \(gym.bar.name) (\(gym.bar.weight.formatted()) \(gym.bar.unit.rawValue))").font(.subheadline).foregroundStyle(AtlasDesign.Ink.secondary)
            }
            Picker("Loading", selection: $sides) {
                Text("Both sides").tag(2)
                Text("One side").tag(1)
            }.pickerStyle(.segmented)
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                TextField("Target in \(store.unit.rawValue)", text: $target).keyboardType(.decimalPad).focused($typing)
                    .padding(.horizontal, 16).frame(minHeight: 44).background(AtlasDesign.Ink.recessed, in: Capsule())
                Button("Load the bar") { enter() }.buttonStyle(ChipStyle(isOn: true))
            }
            if let message { Text(message) }
            if let difference, abs(difference) >= 0.005 { Text("The nearest load is \(mass(abs(difference))) \(difference < 0 ? "below" : "above") the target.") }
            VStack(alignment: .leading, spacing: 8) {
                bar
                Text(loaded.isEmpty ? "No plates on the bar" : (sides == 1 ? "Loaded" : "Each side") + ": " + weights(loaded)).font(.title3)
                if previous != nil { change(PlateLoad.change(from: last, to: loaded)) }
            }
            VStack(alignment: .leading, spacing: 8) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 215 : 74))]) {
                    ForEach(rack.plates.keys.sorted(by: >), id: \.self) { size in
                        let count = (rack.plates[size] ?? 0) / sides - loaded.filter { $0 == size }.count
                        RackPlate(size: size, unit: rack.unit, collar: collar, reduced: reduced) {
                            if loaded.filter({ $0 == size }).count < (rack.plates[size] ?? 0) / sides { update(loaded + [size]) }
                        }.disabled(count <= 0)
                    }
                }
                Text("Tap a plate or drag it onto the bar. Swipe across the bar to take one off.").font(.footnote).foregroundStyle(AtlasDesign.Ink.secondary)
                if !loaded.isEmpty { Button("Take off the last plate") { remove() }.buttonStyle(WordsStyle()) }
            }
            if let apply, total > 0 {
                Button("Use \(mass(total))") { apply(rack.unit.kg(total)); dismiss() }.buttonStyle(AtlasActionStyle(emphasis: .primary))
            }
            warmup
        }
        .coordinateSpace(name: "rack")
        .navigationTitle("Plate calculator").navigationBarTitleDisplayMode(.inline)
        .tint(AtlasDesign.Ink.primary)
        .onChange(of: sides, initial: true) { _, _ in
            let amount = target.isEmpty ? kg : TypedNumber.value(target).map { store.unit.kg($0) }
            loaded = []
            if let amount {
                target = store.unit.from(kg: amount).formatted(.number.grouping(.never).precision(.fractionLength(0...2)))
                enter()
            }
        }
    }

    private var bar: some View {
        GeometryReader { geo in
            let width = min(30, (geo.size.width - 82) / CGFloat(max(loaded.count, 1)))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(AtlasDesign.Ink.primary.opacity(0.35)).frame(height: 11)
                HStack(spacing: 0) {
                    RoundedRectangle(cornerRadius: 3).frame(width: 10, height: 42)
                    ForEach(loaded.indices, id: \.self) { index in
                        let size = loaded[index]
                        let lastPlate = index == loaded.count - 1
                        RoundedRectangle(cornerRadius: 5)
                            .fill(Look.shared.palette.tone(.training, index.isMultiple(of: 2) ? 0.6 : 0.4).color)
                            .frame(width: max(2, width - 1), height: 35 + 86 * size / max(size, rack.plates.keys.max() ?? size))
                            .padding(.trailing, 1)
                            .keyframeAnimator(initialValue: CGFloat.zero, trigger: snap) { view, x in
                                view.offset(x: lastPlate ? x : 0)
                            } keyframes: { _ in
                                MoveKeyframe(24)
                                SpringKeyframe(0, duration: 0.2, spring: .snappy)
                            }
                    }
                    Color.clear.frame(width: 1, height: 2)
                        .onGeometryChange(for: CGPoint.self) { proxy in
                            let box = proxy.frame(in: .named("rack"))
                            return CGPoint(x: box.midX, y: box.midY)
                        } action: { collar = $0 }
                }.padding(.leading, 48)
            }
            .frame(height: 124).contentShape(Rectangle())
            .gesture(DragGesture().onEnded { value in
                if value.predictedEndTranslation.width > 60 { remove() }
            })
        }.frame(height: 124).accessibilityHidden(true)
    }

    @ViewBuilder private var warmup: some View {
        let kg = rack.unit.kg(total)
        let ramp = sides == 2 ? store.warmup(for: kg) :
            WarmupRamp.build(for: total, in: rack.unit, bar: gym.bar, rack: rack, sides: sides)
        if let ramp, !ramp.steps.isEmpty {
            AtlasSection("Warm-up") {
                VStack(spacing: 0) {
                    ForEach(ramp.steps.indices, id: \.self) { index in
                        let step = ramp.steps[index]
                        AtlasRow("\(mass(step.weight)) × \(step.reps)", detail: words(step.change))
                    }
                    AtlasRow("Working weight", detail: words(ramp.final), value: mass(total))
                }
            }
        }
    }

    @ViewBuilder private func change(_ change: PlateLoad.Change) -> some View {
        if let text = words(change) { Text(text).foregroundStyle(AtlasDesign.Ink.secondary) }
    }

    private func words(_ change: PlateLoad.Change) -> String? {
        let parts = [change.remove.isEmpty ? nil : "Take off \(weights(change.remove))", change.add.isEmpty ? nil : "Add \(weights(change.add))"].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: ". ")
    }

    private func mass(_ size: Double) -> String {
        size.formatted(.number.precision(.fractionLength(0...2))) + " " + rack.unit.rawValue
    }
    private func weights(_ list: [Double]) -> String { list.map(mass).joined(separator: ", ") }
    private func solve(_ kg: Double, on plates: [Double]) -> PlateLoad? {
        sides == 2 ? store.plates(for: kg, on: plates) :
            PlateLoad.solve(kg, in: .kg, bar: gym.bar, rack: rack, sides: 1, current: plates)
    }
    private func enter() {
        guard let target = TypedNumber.value(target), (0.01...10000).contains(target) else {
            message = "Enter a weight between 0.01 and 10,000 \(store.unit.rawValue)."
            return
        }
        typing = false
        guard let solution = solve(store.unit.kg(target), on: loaded.isEmpty ? last : loaded) else {
            message = "The bar weighs more than this target."
            difference = nil
            return
        }
        update(solution.plates, notify: false)
        difference = solution.difference
    }
    private func remove() {
        if !loaded.isEmpty { update(Array(loaded.dropLast())) }
    }
    private func update(_ plates: [Double], notify: Bool = true) {
        let added = plates.count > loaded.count
        let policy = MotionBudgetPolicy.current(reduceMotion: reduced, inSession: apply != nil)
        if notify {
            HapticPlayer.shared.play(added ? .plateOn : .plateOff)
            if added && policy.level != .still { snap += 1 }
        }
        message = nil
        difference = nil
        withAnimation(policy.level == .still || !notify ? nil : .snappy(duration: 0.2)) { loaded = plates }
    }
}

private struct RackPlate: View {
    let size: Double
    let unit: MassUnit
    let collar: CGPoint
    let reduced: Bool
    let add: () -> Void
    @GestureState private var offset = CGSize.zero
    @State private var caught = false

    var body: some View {
        Button(action: add) {
            Text("\(size.formatted()) \(unit.rawValue)").font(.callout.monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 52).background(AtlasDesign.Paper.white(0.5), in: Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Add \(size.formatted()) \(unit.rawValue)")
        .offset(reduced || caught ? .zero : offset)
        .zIndex(offset == .zero ? 0 : 2)
        .simultaneousGesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("rack"))
            .updating($offset) { value, drag, _ in drag = value.translation }
            .onChanged { value in
                if !caught && hypot(value.location.x - collar.x, value.location.y - collar.y) <= 24 {
                    caught = true
                    add()
                }
            }
            .onEnded { _ in caught = false })
    }
}
