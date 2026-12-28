import SwiftUI

/// A small pentagon with its tip up and slightly rounded corners.
struct PentagonShape: InsettableShape {
    var inset: CGFloat = 0

    func inset(by amount: CGFloat) -> PentagonShape { PentagonShape(inset: inset + amount) }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width / 1.902, rect.height / 1.809) - inset, center = CGPoint(x: rect.midX, y: rect.midY + radius * 0.0955)
        let corners = (0..<5).map { index -> CGPoint in
            let angle = Double(index) * PentagonGrid.fifth
            return CGPoint(x: center.x + radius * sin(angle), y: center.y - radius * cos(angle))
        }
        var path = Path()
        path.move(to: CGPoint(x: (corners[4].x + corners[0].x) / 2, y: (corners[4].y + corners[0].y) / 2))
        for index in 0..<5 { path.addArc(tangent1End: corners[index], tangent2End: corners[(index + 1) % 5], radius: radius * 0.16) }
        path.closeSubpath()
        return path
    }
}
