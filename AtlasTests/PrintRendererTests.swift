import PDFKit
import Testing
@testable import Atlas

@MainActor
struct PrintRendererTests {
    @Test func aShortSheetIsOnePageWithItsText() throws {
        let sheet = PrintSheet(title: "Legs", subtitle: "Home gym", sections: [.init(title: "Exercises", rows: [.init(text: "Back squat", detail: "102.5 kg, 8 reps", boxes: 3)]), .init(title: "Nothing here", rows: [])])
        let pdf = try #require(PDFDocument(data: PrintRenderer(size: PrintRenderer.letter).pdf(sheet)))
        let text = try #require(pdf.string)
        #expect(pdf.pageCount == 1 && pdf.page(at: 0)?.bounds(for: .mediaBox).size == PrintRenderer.letter)
        #expect(["Legs", "Home gym", "Exercises", "Back squat", "102.5 kg, 8 reps"].allSatisfy(text.contains))
        #expect(!text.contains("Nothing here"))
    }

    @Test func aLongListGoesOnWithoutLosingARow() throws {
        let rows = (1...120).map { PrintSheet.Row(text: "Item number \($0) with a name that is long enough to need more than one line on the narrow paper people have at home, in every font", isDone: $0 == 1) }
        let pdf = try #require(PDFDocument(data: PrintRenderer(size: PrintRenderer.a4).pdf(PrintSheet(title: "Race", sections: [.init(title: "Night before", rows: rows)]))))
        let text = try #require(pdf.string)
        #expect(pdf.pageCount > 3)
        #expect((1...120).allSatisfy { text.contains("Item number \($0) with") })
    }

    @Test func thePaperFollowsTheRegion() {
        #expect(PrintRenderer.paper(Locale(identifier: "en_US")) == PrintRenderer.letter)
        #expect(PrintRenderer.paper(Locale(identifier: "de_DE")) == PrintRenderer.a4)
    }
}
