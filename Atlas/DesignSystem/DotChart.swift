import SwiftUI

/// Numbers over time as columns of dots. Touch or drag across it to read one of them.
struct DotChart: View {
    struct Bar: Equatable, Sendable {
        /// Nil means there is nothing for this place, which is never zero.
        var value: Double?
        /// When or what it was, such as "Mon, Dec 7".
        var name: String
        /// The value with its unit.
        var text: String
        var role: DotRole?
        init(_ value: Double?, name: String, text: String, role: DotRole? = nil) { (self.value, self.name, self.text, self.role) = (value, name, text, role) }
    }

    enum Form: Equatable, Sendable {
        /// Columns from the ground, for amounts that add up.
        case amount
        /// One mark at the height of the value, for a reading that goes up and down.
        case level
    }

    let bars: [Bar]
    let role: DotRole
    var form = Form.amount
    /// The usual or the planned range.
    var usual: ClosedRange<Double>?
    /// What VoiceOver calls it.
    var name = "Chart"
    var tallest: CGFloat = 170
    @Binding var chosen: Int?
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let layout = Self.layout(bars.count), reading = chosen.flatMap { bars.indices.contains($0) ? bars[$0] : nil }
        VStack(alignment: .leading, spacing: 8) {
            DotView(picture: .chart(bars, role: role, form: form, usual: usual, palette: Look.shared.palette), focus: chosen.map { $0 + 1 })
                .frame(maxWidth: .infinity, maxHeight: size.isAccessibilitySize ? tallest * 0.7 : tallest)
                .overlay {
                    GeometryReader { space in
                        let step = min(space.size.width / Double(layout.width), space.size.height / Double(layout.rows)), left = (space.size.width - step * Double(layout.width)) / 2
                        Color.clear.contentShape(Rectangle())
                            .onTapGesture { place in
                                let index = Self.index(at: (place.x - left) / step, layout, bars.count)
                                choose(index == chosen ? nil : index)
                            }
                            .simultaneousGesture(DragGesture(minimumDistance: 14).onChanged { drag in
                                guard abs(drag.translation.width) > abs(drag.translation.height) else { return }
                                choose(Self.index(at: (drag.location.x - left) / step, layout, bars.count))
                            })
                    }
                }
            HStack(alignment: .firstTextBaseline) {
                if let reading {
                    Text(reading.name).foregroundStyle(AtlasDesign.Ink.secondary)
                    Spacer(minLength: 8)
                    Text(reading.value == nil ? "Nothing recorded" : reading.text).font(.body.weight(.medium).monospacedDigit())
                } else {
                    Text(bars.first?.name ?? "").lineLimit(1).minimumScaleFactor(0.5)
                    Spacer(minLength: 8)
                    Text(bars.count > 1 ? bars.last?.name ?? "" : "").lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .font(.footnote).foregroundStyle(reading == nil ? AtlasDesign.Ink.secondary : AtlasDesign.Ink.primary).frame(minHeight: 22)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(reading.map { "\($0.name), \($0.value == nil ? "nothing recorded" : $0.text)" } ?? "\(bars.count) places")
        .accessibilityHint("Swipe up or down to read each one")
        .accessibilityAdjustableAction { direction in
            let at = chosen ?? bars.count
            choose(min(max(direction == .increment ? at + 1 : at - 1, 0), max(bars.count - 1, 0)))
        }
    }

    private func choose(_ index: Int?) {
        guard index != chosen else { return }
        chosen = index
        HapticPlayer.shared.play(.tick)
    }

    struct Layout: Equatable { let thick: Int, gap: Int, width: Int, rows: Int }

    /// Few places get wide columns and many get narrow ones, so the dots stay about the same size.
    nonisolated static func layout(_ count: Int) -> Layout {
        let count = max(count, 1)
        let (thick, gap) = count <= 5 ? (5, 1) : count <= 8 ? (4, 1) : count <= 16 ? (2, 1) : count <= 31 ? (1, 1) : (1, 0)
        let width = count * (thick + gap) - gap
        return Layout(thick: thick, gap: gap, width: width, rows: min(max(Int((Double(width) * 0.36).rounded()), 9), 24))
    }

    private static func index(at x: Double, _ layout: Layout, _ count: Int) -> Int { min(max(Int(x / Double(layout.thick + layout.gap)), 0), max(count - 1, 0)) }
}

extension DotPicture {
    static func chart(_ bars: [DotChart.Bar], role: DotRole, form: DotChart.Form = .amount, usual: ClosedRange<Double>? = nil, palette: DotPalette) -> DotPicture {
        let layout = DotChart.layout(bars.count), step = layout.thick + layout.gap, rows = layout.rows, values = bars.compactMap(\.value)
        let most = max(values.max() ?? 0, usual?.upperBound ?? 0), least = form == .amount ? 0 : min(values.min() ?? 0, usual?.lowerBound ?? .infinity)
        // A level keeps a row free above and below. Even a flat line gets some height.
        let room = max(most - least, form == .level ? most * 0.04 : 0.0001), from = form == .level ? (most + least) / 2 - room * 0.62 : 0, whole = form == .level ? room * 1.24 : room
        func height(_ value: Double) -> Int { min(max(Int(((value - from) / whole * Double(rows)).rounded(form == .amount ? .toNearestOrAwayFromZero : .down)), 0), form == .amount ? rows : rows - 1) }
        let thickness = max(rows / 12, 1), band = usual.map { height($0.lowerBound)...max(height($0.upperBound), height($0.lowerBound)) }
        return grid(columns: layout.width, rows: rows, palette: palette) { x, y in
            guard x % step < layout.thick, bars.indices.contains(x / step) else { return nil }
            let bar = bars[x / step], up = rows - 1 - y
            let isOn = bar.value.map { value -> Bool in
                let top = height(value)
                return form == .amount ? value > 0 && up < max(top, 1) : up >= top - (thickness - 1) && up <= top
            } ?? false
            let isUsual = band.map { form == .amount ? up < $0.upperBound && up >= $0.lowerBound : $0.contains(up) } ?? false
            return Cell(bar.role ?? role, lit: isOn ? 1 : 0, hint: isUsual ? 1 : 0, part: x / step + 1)
        }
    }
}
