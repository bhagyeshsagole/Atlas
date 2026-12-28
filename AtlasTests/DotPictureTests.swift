import CoreGraphics
import Foundation
import Testing
@testable import Atlas

@MainActor
@Suite("Pictures out of dots")
struct DotPictureTests {
    private let palette = DotPalette(colors: .oceanCoral)

    /// A finger on the middle of the square has to open the part whose name VoiceOver reads there.
    private func check(_ picture: DotPicture, _ owns: (DotPicture.Dot) -> Bool, _ name: String) {
        guard picture.dots.contains(where: owns) else { return }
        let place = picture.place(of: owns)
        let inside = picture.dots.filter { place.contains(CGPoint(x: $0.x, y: $0.y)) }
        #expect(!inside.isEmpty && inside.allSatisfy(owns), "\(name)")
        #expect(picture.dot(near: place.midX, place.midY).map(owns) == true, "\(name)")
        #expect(place.minX >= 0 && place.minY >= 0 && place.maxX <= picture.width && place.maxY <= picture.height, "\(name)")
    }

    @Test("Each corner of the day and the body in the middle have their spoken name over their own dots", arguments: [3, 4, 5])
    func corners(count: Int) {
        let parts = [DotRole.sleep, .energy, .protein, .training, .goalStep].prefix(count).map { DotPicture.Part($0, 0.5) }
        let picture = DotPicture.pentagon(size: 9, core: 3, parts: Array(parts), body: [.init(.hrv, 1), .init(.breathing, 0.5), .init(.pulse, 0.7)], palette: palette)
        for index in 0..<count { check(picture, { $0.part == index }, "corner \(index)") }
        check(picture, { $0.part >= DotPicture.bodyPart }, "body")
    }

    @Test("Each muscle has its spoken name over its own dots")
    func muscles() {
        let picture = DotPicture.week([], palette: palette)
        for (index, name) in BodyMap.muscles.enumerated() { check(picture, { $0.part == index }, name) }
    }

    @Test("A milestone shows one pentagon for each thing up to twelve, and one dot for each above", arguments: Milestone.catalog)
    func milestones(_ milestone: Milestone) {
        let picture = DotPicture.count(milestone.threshold, palette: palette), lit = picture.dots.filter { $0.lit > 0 }
        #expect(milestone.threshold <= 12 ? Set(lit.map(\.part)).count == milestone.threshold : lit.count == milestone.threshold)
    }

    @Test("Names under a picture stay under their part, inside it and apart")
    func labels() {
        // A short deep sleep, then the time awake in the last column.
        let labels = DotPicture.stageLabels([(.deep, 25), (.rem, 95), (.light, 260), (.awake, 20)])
        #expect(labels.map(\.text) == ["Deep", "REM", "Light", "Awake"])
        #expect(labels[0].start == 0 && zip(labels, labels.dropFirst()).allSatisfy { $0.start < $1.start })
        for widths: [CGFloat] in [[31, 30, 32, 42], [70, 66, 72, 94]] {
            let places = PictureLabelLayout.places(starts: labels.map(\.start), widths: widths, room: 323)
            #expect(places[0] >= 0 && places[3] + widths[3] <= 323)
            #expect((1..<4).allSatisfy { places[$0] >= places[$0 - 1] + widths[$0 - 1] })
        }
        #expect(DotPicture.stageLabels([]).isEmpty)
    }
}
