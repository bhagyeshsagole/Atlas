import UIKit

/// Draws a `PrintSheet` as a PDF. Long lists go on to the next page, and a row is never cut in half.
struct PrintRenderer {
    static let letter = CGSize(width: 612, height: 792)
    static let a4 = CGSize(width: 595, height: 842)
    /// The paper people have at home.
    static func paper(_ locale: Locale = .current) -> CGSize { ["US", "CA", "MX"].contains(locale.region?.identifier ?? "") ? letter : a4 }

    var size = Self.paper()
    private let margin = 48.0

    @MainActor
    func pdf(_ sheet: PrintSheet) -> Data {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: sheet.title, kCGPDFContextCreator as String: "Atlas"]
        return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size), format: format).pdfData { context in
            var y = margin
            context.beginPage()
            func height(_ text: NSAttributedString, _ width: Double) -> Double {
                ceil(text.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height)
            }
            func room(_ needed: Double) {
                guard y + needed > size.height - margin, y > margin else { return }
                context.beginPage()
                y = margin
            }
            func write(_ string: String, _ font: UIFont, gray: Double = 0, after: Double) {
                let text = NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: UIColor(white: gray, alpha: 1)])
                let width = size.width - margin * 2, needed = height(text, width)
                room(needed)
                text.draw(with: CGRect(x: margin, y: y, width: width, height: needed), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                y += needed + after
            }

            write(sheet.title, .systemFont(ofSize: 24, weight: .semibold), after: 4)
            if let subtitle = sheet.subtitle, !subtitle.isEmpty { write(subtitle, .systemFont(ofSize: 12), gray: 0.35, after: 4) }
            for section in sheet.sections where !section.rows.isEmpty {
                y += 16
                // A heading stays with its first row.
                room(56)
                write(section.title, .systemFont(ofSize: 14, weight: .semibold), after: 8)
                for row in section.rows {
                    let side = 11.0, boxes = Double(max(0, row.boxes)), left = margin + boxes * (side + 5) + 5
                    let text = NSMutableAttributedString(string: row.text, attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black])
                    if let detail = row.detail, !detail.isEmpty {
                        text.append(NSAttributedString(string: "  " + detail, attributes: [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor(white: 0.35, alpha: 1)]))
                    }
                    let width = max(80, size.width - margin - left), needed = max(side + 4, height(text, width))
                    room(needed)
                    for box in 0..<max(0, row.boxes) {
                        let path = UIBezierPath(roundedRect: CGRect(x: margin + Double(box) * (side + 5), y: y + 2, width: side, height: side), cornerRadius: 2)
                        path.lineWidth = 0.8
                        UIColor.black.setStroke()
                        path.stroke()
                        if row.isDone { UIColor.black.setFill(); path.fill() }
                    }
                    text.draw(with: CGRect(x: left, y: y, width: width, height: needed), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                    y += needed + 6
                }
            }
        }
    }
}
