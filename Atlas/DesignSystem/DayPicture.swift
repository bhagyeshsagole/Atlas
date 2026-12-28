import Foundation

extension DotPicture {
    /// A day as a pentagon. A sign the phone is still learning keeps its place and stays faint.
    static func day(_ shape: DayShape, body: BodyResponse?, isLearning: Bool = false, palette: DotPalette) -> DotPicture {
        let parts = shape.corners.map { Part(DotRole($0.kind), $0.value ?? 0, usual: shape.usual?[$0.kind] ?? 0) }
        let signs = (body?.parts ?? []).map { Part(DotRole($0.sign), $0.position) }
        let count = signs.isEmpty ? (isLearning || body?.learning.isEmpty == false ? 1 : 0) : signs.count
        return pentagon(parts: parts, body: signs, signs: count, palette: palette)
    }

    /// The same day about nine dots wide, for the calendar, widgets and lists.
    static func small(_ day: MonthShapes.Small, palette: DotPalette) -> DotPicture {
        let parts = day.kinds.map { Part(DotRole($0), day.parts[$0] ?? 0) }
        let signs = BodyResponse.Sign.allCases.compactMap { sign in day.body[sign].map { Part(DotRole(sign), $0) } }.sorted { $0.role.rawValue < $1.role.rawValue }
        return pentagon(size: 4, core: 1, parts: parts, body: signs, palette: palette)
    }

    /// A day nobody knows anything about, or one that hasn't come yet.
    static func smallEmpty(parts: Int = 5, palette: DotPalette) -> DotPicture { pentagon(size: 4, core: 1, parts: (0..<parts).map { _ in Part(.goalStep, 0) }, body: [], palette: palette) }
}

extension DotRole {
    init(_ kind: DayShape.Kind) {
        self = switch kind { case .sleep: .sleep; case .energy: .energy; case .protein: .protein; case .training: .training; case .goalStep: .goalStep }
    }

    init(_ sign: BodyResponse.Sign) {
        self = switch sign { case .hrv: .hrv; case .breathing: .breathing; case .restingPulse, .sleepingPulse: .pulse }
    }
}
