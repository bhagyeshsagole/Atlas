#if DEBUG
import SwiftUI
import XCTest
@testable import Atlas

@MainActor
final class AthleteStudioTests: XCTestCase {
    private func templateProject(_ stores: AthleteStores, _ saved: StudioProject) throws -> StudioProject {
        let template = try XCTUnwrap(StoryTemplate.all.first { $0.id == saved.template })
        let project = stores.studio.start(template.spacedForPrint, workout: saved.workout)
        XCTAssertGreaterThan(project.layers[1].y - project.layers[0].y, 0.14)
        XCTAssertFalse(project.canUndo)
        return project
    }

    func testStudioPrintsOnlyVisibleLayers() async throws {
        let stores = await PreviewScene.studio.stores()
        defer { stores.close() }
        let saved = try XCTUnwrap(stores.studio.projects.first)
        var project = try templateProject(stores, saved)
        let art = StudioArtwork(stores: stores, workout: project.workout)
        XCTAssertFalse(art.values.isEmpty)
        let initial = project.visible(values: art.values)
        XCTAssertFalse(initial.isEmpty)
        project.add(.init(content: .stat(.bodyweight)), at: .now)
        project.add(.init(content: .stat(.sleep)), at: .now)
        project.add(.init(content: .stat(.restingHeartRate)), at: .now)
        XCTAssertEqual(initial, project.visible(values: art.values))
        let source = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 240)).image { context in
            UIColor.systemIndigo.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 240))
        }
        for format in StudioFormat.allCases {
            project.format = format
            for variant in ["plain", "image", "transparent"] {
                let output = try await art.export(project, photo: variant == "plain" ? nil : source.pngData(),
                                                  cutout: nil, transparent: variant == "transparent")
                let image = try XCTUnwrap(UIImage(data: output.bytes))
                let bitmap = try XCTUnwrap(image.cgImage)
                XCTAssertEqual(bitmap.width, format.width)
                XCTAssertEqual(bitmap.height, format.height)
                let pixel = try XCTUnwrap(bitmap.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
                var color = [UInt8](repeating: 0, count: 4)
                let space = CGColorSpaceCreateDeviceRGB()
                let buffer = try XCTUnwrap(CGContext(data: &color, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                                     space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                buffer.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                XCTAssertEqual(color[3], variant == "transparent" ? 0 : 255)
                let shot = XCTAttachment(data: output.bytes, uniformTypeIdentifier: "public.png")
                shot.name = "athlete-export-\(format.rawValue)-\(variant)"
                shot.lifetime = .keepAlways
                add(shot)
            }
        }
    }

    func testScreensAndMotionControls() async throws {
        let stores = await PreviewScene.studio.stores()
        let multi = await PreviewScene.multiSport.stores()
        defer { stores.close(); multi.close() }
        let before = stores.studio.projects
        let project = try templateProject(stores, XCTUnwrap(before.first))
        let now = PreviewScene.noon
        multi.highlights.set(.wrapped, on: true)
        let span = try XCTUnwrap(Calendar.current.dateInterval(of: .month, for: now))
        let summary = try XCTUnwrap(multi.highlights.wrapped(span).value)
        for dark in [true, false] {
            try await render("athlete-studio", dark: dark) { StudioPage(stores: stores, workout: project.workout) }
            try await render("athlete-editor", dark: dark) { StudioEditor(stores: stores, project: project) }
            try await render("athlete-extras", dark: dark) { HighlightsPage(stores: multi) }
            try await render("athlete-review", dark: dark) { TrainingReview(stores: multi, now: now) }
            try await render("athlete-deck", dark: dark) { ReviewDeck(summary: summary, compare: false) }
            try await render("athlete-converters", dark: dark) { TrainingConverters(stores: multi) }
        }
        try await render("athlete-editor-AX5", dark: true, size: .accessibility5) { StudioEditor(stores: stores, project: project) }
        try await render("athlete-deck-XXXL", dark: false, size: .xxxLarge) { ReviewDeck(summary: summary, compare: true) }
        XCTAssertEqual(stores.studio.projects, before)
    }
}
#endif
