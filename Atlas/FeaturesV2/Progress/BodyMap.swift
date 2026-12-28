import SwiftUI

/// The front and the back of a body in dots. Each dot knows its muscle, so a page can light one group or read a touch.
@MainActor
enum BodyMap {
    struct Place: Sendable { let x, y: Double; let muscle: Int? }

    static let muscles = ["shoulders", "chest", "back", "biceps", "triceps", "forearms", "core", "glutes", "quads", "hamstrings", "calves"]
    /// Dots from head to foot, and the empty columns between the two figures.
    private static let rows = 45, half = 11, gap = 3
    static let places: [Place] = figure(isBack: false, shift: 0) + figure(isBack: true, shift: Double(half * 2 + gap))
    static let width = Double(half * 4 + gap), height = Double(rows)

    private static func figure(isBack: Bool, shift: Double) -> [Place] {
        let step = 296.0 / Double(rows), body = silhouette
        var limbs: [(String, Path)] = [
            ("shoulders", limb([34, 48, 46, 50, 56, 60, 54, 79, 40, 72])), ("forearms", limb([45, 107, 56, 108, 70, 146, 58, 150, 46, 130])),
            (isBack ? "triceps" : "biceps", limb([40, 76, 54, 80, 58, 108, 45, 106, 38, 84])), ("calves", limb([10, 225, 32, 223, 36, 243, 32, 276, 16, 276, 10, 244])),
        ]
        limbs += isBack ? [("back", limb([0, 48, 34, 50, 40, 72, 36, 84, 28, 114, 26, 128, 0, 128])), ("glutes", limb([0, 129, 27, 129, 34, 148, 32, 160, 0, 160])), ("hamstrings", limb([2, 161, 36, 161, 36, 190, 30, 216, 8, 220]))]
            : [("chest", limb([0, 52, 32, 50, 40, 70, 32, 82, 0, 82])), ("core", limb([0, 83, 34, 83, 27, 114, 27, 130, 33, 150, 0, 154])), ("quads", limb([2, 155, 34, 152, 37, 184, 30, 216, 6, 220]))]
        var found: [Place] = []
        for row in 0..<rows {
            for column in 0..<half {
                // Half a step from the middle, so both sides mirror.
                let x = (Double(column) + 0.5) * step, y = (Double(row) + 0.5) * step, point = CGPoint(x: 72 + x, y: y + 1)
                guard body.contains(point) else { continue }
                let muscle = limbs.first { $0.1.contains(CGPoint(x: x, y: y)) }.flatMap { muscles.firstIndex(of: $0.0) }
                for side in [-1.0, 1.0] { found.append(Place(x: shift + Double(half) + side * (Double(column) + 0.5), y: Double(row) + 0.5, muscle: muscle)) }
            }
        }
        return found
    }

    private static func limb(_ points: [Double]) -> Path {
        Path { path in
            path.addLines(stride(from: 0, to: points.count, by: 2).map { CGPoint(x: points[$0], y: points[$0 + 1]) })
            path.closeSubpath()
        }
    }

    private static var silhouette: Path {
        Path { path in
            path.move(to: .init(x: 72, y: 2))
            path.addCurve(to: .init(x: 82, y: 36), control1: .init(x: 90, y: 1), control2: .init(x: 90, y: 27))
            path.addLine(to: .init(x: 82, y: 43))
            path.addCurve(to: .init(x: 125, y: 73), control1: .init(x: 105, y: 51), control2: .init(x: 125, y: 44))
            for (x, y) in [(130, 108), (140, 149), (143, 167), (134, 167), (130, 149), (115, 115), (108, 89), (100, 116), (107, 174), (102, 219), (107, 244), (101, 279), (109, 294), (91, 294), (85, 240), (78, 170), (72, 160)] {
                path.addLine(to: .init(x: CGFloat(x), y: CGFloat(y)))
            }
            path.closeSubpath()
        }
    }
}

extension DotPicture {
    /// `cell` says how a muscle looks. Head, hands and feet stay faint.
    @MainActor static func body(palette: DotPalette, _ cell: (String) -> Cell) -> DotPicture {
        let cells = BodyMap.muscles.map(cell)
        return DotPicture(dots: BodyMap.places.map { place in
            let cell = place.muscle.map { cells[$0] } ?? Cell(.goalStep, hint: 0)
            let light = 0.5 - (place.x / BodyMap.width - 0.5) * 0.2 - (place.y / BodyMap.height - 0.5) * 0.4
            return Dot(x: place.x, y: place.y, tone: palette.tone(cell.role, (cell.shade ?? 0.45) + 0.12 * (light - 0.5)), gray: cell.role.gray, isBody: cell.role.isBody, part: place.muscle ?? -1,
                       order: 1 - place.y / BodyMap.height, reach: abs(place.y / BodyMap.height - 0.4), lit: cell.lit, hint: cell.hint)
        }, width: BodyMap.width, height: BodyMap.height)
    }

    /// Strength against the person's own starting mark. Each answer has its own form.
    @MainActor static func strength(_ marks: [MuscleMark], palette: DotPalette) -> DotPicture {
        let byName = Dictionary(marks.map { ($0.muscle, $0) }, uniquingKeysWith: { first, _ in first })
        return body(palette: palette) { name in
            guard let mark = byName[name] else { return Cell(.training) }
            return switch mark.state {
            case .learning: Cell(.training, hint: 0.45)
            case .startingMark: Cell(.training, hint: 1)
            case .tooClose: Cell(.protein, lit: 1, shade: 0.8)
            // Deeper with every percent, up to a fifth more than at the start.
            case .stronger: Cell(.training, lit: 1, shade: 0.55 - 0.4 * min((mark.percent ?? 5) / 20, 1))
            case .weaker: Cell(.breathing, lit: 1, shade: 0.45)
            }
        }
    }

    /// Hard sets of the last seven days. Twelve or more fill the color.
    @MainActor static func week(_ weeks: [MuscleWeek], palette: DotPalette) -> DotPicture {
        let sets = Dictionary(weeks.map { ($0.muscle, $0.sets) }, uniquingKeysWith: { first, _ in first })
        return body(palette: palette) { name in
            guard let count = sets[name], count > 0 else { return Cell(.training) }
            return Cell(.training, lit: 1, shade: 0.85 - 0.65 * min(count / 12, 1))
        }
    }
}

/// The body in dots, with a touch for each muscle.
struct BodyPicture: View {
    let picture: DotPicture
    @Binding var muscle: String?
    var spoken: (String) -> String = { $0.athleteTitle }

    var body: some View {
        DotView(picture: picture, focus: muscle.flatMap { BodyMap.muscles.firstIndex(of: $0) }, lightsUp: true)
            .overlay {
                GeometryReader { space in
                    Color.clear.contentShape(Rectangle()).onTapGesture { place in
                        let step = min(space.size.width / picture.width, space.size.height / picture.height)
                        let x = (place.x - (space.size.width - picture.width * step) / 2) / step, y = (place.y - (space.size.height - picture.height * step) / 2) / step
                        let part = picture.dot(near: x, y)?.part, found = part.flatMap { BodyMap.muscles.indices.contains($0) ? BodyMap.muscles[$0] : nil }
                        HapticPlayer.shared.play(.tick)
                        withAnimation(.smooth(duration: 0.25)) { muscle = found == muscle ? nil : found }
                    }
                }
            }
            .accessibilityRepresentation {
                SpokenParts(picture: picture, parts: BodyMap.muscles.enumerated().map { index, name in .init(id: "muscle.\(name)", words: spoken(name), owns: { $0.part == index }) { muscle = name } })
            }
    }
}
