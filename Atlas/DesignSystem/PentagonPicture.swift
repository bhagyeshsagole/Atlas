import Foundation
import Synchronization

/// The dots of a pentagon with its tip up: a square grid cut to the shape, the body in the middle and the person's parts around it.
/// Where each dot belongs is worked out once for a size, because sorting them is the expensive part.
struct PentagonGrid: Sendable {
    struct Spot: Sendable {
        let x: Double, y: Double
        let isCore: Bool
        /// Which part, clockwise from the tip.
        let part: Int
        /// Its turn within the part, and how many the part has. The turn is the same every time the app opens.
        var turn = 0
        var count = 1
        let distance: Double
        let shade: Double
    }

    struct Key: Hashable, Sendable { let size: Int, core: Int, parts: Int, signs: Int }

    let key: Key
    let spots: [Spot]

    static let fifth = 2 * Double.pi / 5

    /// The size of the pentagon that has this place on its edge.
    static func distance(_ x: Double, _ y: Double) -> Double {
        let reach = (0..<5).map { side -> Double in
            let angle = (Double(side) + 0.5) * fifth
            return x * sin(angle) - y * cos(angle)
        }.max() ?? 0
        return max(reach, 0) / cos(fifth / 2)
    }

    private static func scatter(_ x: Int, _ y: Int) -> Double {
        let value = sin(Double(x) * 127.1 + Double(y) * 311.7) * 43_758.5453
        return value - value.rounded(.down)
    }

    private init(_ key: Key) {
        self.key = key
        let size = Double(key.size), core = key.signs > 0 ? Double(key.core) : -1
        var spots: [Spot] = [], chance: [Double] = []
        for y in -key.size...key.size {
            for x in -key.size...key.size {
                let distance = Self.distance(Double(x), Double(y))
                guard distance <= size + 0.4 else { continue }
                let degrees = (atan2(Double(x), -Double(y)) * 180 / .pi + 360.01).truncatingRemainder(dividingBy: 360)
                let isCore = distance <= core + 0.5, slices = Double(isCore ? key.signs : key.parts), wide = 360 / slices
                let part = Int((degrees + wide / 2).truncatingRemainder(dividingBy: 360) / wide)
                let light = 0.5 - (Double(x) * 0.5 + Double(y) * 0.86) / size / 2, far = (distance - max(core, 0)) / (size - max(core, 0))
                spots.append(Spot(x: Double(x), y: Double(y), isCore: isCore, part: min(part, Int(slices) - 1), distance: distance,
                                  shade: isCore ? 0.42 + 0.12 * light : min(max(0.34 + 0.1 * far + 0.24 * light, 0.1), 0.72)))
                chance.append(Self.scatter(x, y))
            }
        }
        // Lit dots pack near the middle and thin out toward the edge.
        let spread = (size - max(core, 0)) * 0.95
        for part in 0..<key.parts {
            let own = spots.indices.filter { !spots[$0].isCore && spots[$0].part == part }.sorted { spots[$0].distance + chance[$0] * spread < spots[$1].distance + chance[$1] * spread }
            for (turn, index) in own.enumerated() { (spots[index].turn, spots[index].count) = (turn, own.count) }
        }
        self.spots = spots
    }

    private static let made = Mutex<[Key: PentagonGrid]>([:])

    static func of(size: Int, core: Int, parts: Int, signs: Int) -> PentagonGrid {
        made.withLock { made in
            let key = Key(size: size, core: core, parts: max(parts, 1), signs: signs)
            if let known = made[key] { return known }
            let grid = PentagonGrid(key)
            made[key] = grid
            return grid
        }
    }
}

extension DotPicture {
    struct Part: Equatable, Sendable {
        var role: DotRole
        /// The share of its dots to light.
        var value: Double
        var usual = 0.0
        init(_ role: DotRole, _ value: Double, usual: Double = 0) { (self.role, self.value, self.usual) = (role, value, usual) }
    }

    /// The parts of the body in the middle are numbered after the others, from `bodyPart` on.
    static let bodyPart = 10

    /// `signs` counts the body signals the middle is divided into. When it is larger than `body`, the rest stays faint.
    static func pentagon(size: Int = 11, core: Int = 4, parts: [Part], body: [Part], signs: Int? = nil, palette: DotPalette) -> DotPicture {
        let grid = PentagonGrid.of(size: size, core: core, parts: parts.count, signs: signs ?? body.count)
        let radius = Double(size) + 0.55, width = radius * 1.902 + 0.4, height = radius * 1.809 + 0.4
        let inner = Double(core) + 0.5
        let dots = grid.spots.map { spot -> Dot in
            var dot = Dot(x: spot.x + width / 2, y: spot.y + radius + 0.2, tone: .ink, gray: 0.3, reach: spot.distance / Double(size))
            if spot.isCore {
                let sign = body.indices.contains(spot.part) ? body[spot.part] : nil
                dot.isBody = true
                dot.part = bodyPart + spot.part
                dot.tone = palette.tone(sign?.role ?? .hrv, spot.shade)
                dot.gray = (sign?.role ?? .hrv).gray
                dot.order = spot.distance / inner
                if let sign {
                    dot.lit = min(max((0.267 + 0.755 * sign.value) * inner - spot.distance + 0.5, 0), 1)
                    dot.hint = spot.distance <= 0.645 * inner ? 1 : 0
                }
            } else if parts.indices.contains(spot.part) {
                let part = parts[spot.part], count = Double(spot.count), soft = max(1, count * 0.12)
                dot.part = spot.part
                dot.tone = palette.tone(part.role, spot.shade)
                dot.gray = part.role.gray
                dot.order = Double(spot.turn) / count
                dot.lit = part.value <= 0 ? 0 : min(max((part.value * (count + soft) - Double(spot.turn)) / soft, 0), 1)
                dot.hint = part.usual * count > Double(spot.turn) + 0.5 ? 1 : 0
            }
            return dot
        }
        return DotPicture(dots: dots, width: width, height: height)
    }
}
