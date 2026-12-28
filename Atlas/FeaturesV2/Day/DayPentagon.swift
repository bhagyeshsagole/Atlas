import SwiftUI

/// The day as a pentagon that people can touch, part by part.
struct DayPentagon: View {
    let shape: DayShape
    let response: ViewState<BodyResponse>
    @Binding var part: DayPart?
    var wave = 0
    var lightsUp = false
    /// Nobody can add to a day of a friend.
    var canTap = true
    @Environment(\.dynamicTypeSize) private var type

    private var isLearning: Bool { if case .insufficientData = response { true } else { false } }
    private var picture: DotPicture { .day(shape, body: response.value, isLearning: isLearning, palette: Look.shared.palette) }

    private var focus: Int? {
        guard let part else { return nil }
        return part == .body ? DotPicture.bodyPart : shape.corners.firstIndex { DayPart($0.kind) == part }
    }

    private func part(of dot: DotPicture.Dot) -> DayPart? {
        dot.part >= DotPicture.bodyPart ? .body : shape.corners.indices.contains(dot.part) ? DayPart(shape.corners[dot.part].kind) : nil
    }

    var body: some View {
        let picture = picture
        DotView(picture: picture, focus: focus, wave: wave, lightsUp: lightsUp)
            .overlay {
                GeometryReader { space in
                    Color.clear.contentShape(Rectangle()).onTapGesture { place in
                        guard canTap else { return }
                        let step = min(space.size.width / picture.width, space.size.height / picture.height)
                        let x = (place.x - (space.size.width - picture.width * step) / 2) / step, y = (place.y - (space.size.height - picture.height * step) / 2) / step
                        // A touch beside the pentagon closes the panel, and so does a second one on the same part.
                        choose(picture.dot(near: x, y).flatMap(part(of:)))
                    }
                }
            }
            .accessibilityRepresentation {
                if canTap {
                    SpokenParts(picture: picture, parts: shape.corners.enumerated().map { index, corner in
                        .init(id: "day.\(corner.kind.rawValue)", words: "\(corner.spoken), add", owns: { $0.part == index }) { part = DayPart(corner.kind) }
                    } + [.init(id: "day.body", words: bodySpoken, owns: { $0.part >= DotPicture.bodyPart }) { part = .body }])
                } else {
                    Text((shape.corners.map(\.spoken) + [bodySpoken]).joined(separator: ". "))
                }
            }
    }

    private var bodySpoken: String {
        let parts = response.value?.parts ?? []
        return parts.isEmpty ? "Your body, no readings yet" : "Your body. " + parts.map(\.spoken).joined(separator: " ")
    }

    private func choose(_ next: DayPart?) {
        let new = next == part ? nil : next
        guard new != part else { return }
        HapticPlayer.shared.play(.tick)
        withAnimation(.smooth(duration: 0.28)) { part = new }
    }
}

/// Under the pentagon: how the body answered, in one word each.
struct BodyWords: View {
    let response: ViewState<BodyResponse>
    let open: () -> Void
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        if let value = response.value, !value.parts.isEmpty {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
            Button(action: open) {
                VStack(spacing: 6) {
                    layout {
                        ForEach(value.parts) { part in
                            VStack(spacing: 2) {
                                Text(part.word).font(.title3)
                                HStack(spacing: 5) {
                                    SignDot(role: DotRole(part.sign))
                                    Text(part.sign == .restingPulse || part.sign == .sleepingPulse ? "Pulse" : part.sign.title).font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(part.spoken)
                        }
                    }
                    if case .stale(_, let date) = response, !Calendar.current.isDateInToday(date) {
                        Text("Measured \(Words.day(date).lowercased())").font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        } else if case .insufficientData(let days, let needed) = response, days < needed {
            Text("Your body joins the middle after \(needed - days) more \(needed - days == 1 ? "night" : "nights") with your watch or band.")
                .font(AtlasDesign.TypeStyle.support).foregroundStyle(AtlasDesign.Ink.secondary).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
    }
}

/// The dot in front of a name, in the form of its role: a ring for the body when color can't say it.
struct SignDot: View {
    let role: DotRole
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @ScaledMetric(relativeTo: .footnote) private var size = 11.0

    var body: some View {
        Group {
            if DisplayUse.now(differentiate).usesForm, role.isBody {
                Circle().strokeBorder(role.ink, lineWidth: size * 0.3)
            } else {
                Circle().fill(role.fill)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
