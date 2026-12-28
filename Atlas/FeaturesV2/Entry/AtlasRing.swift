import SwiftUI

/// The Atlas logo in the proportions of the app icon. It is black on a light background and white on a dark one.
struct AtlasRing: View {
    /// The size of the system launch image, so the mark keeps its size as the app opens.
    static let diameter: CGFloat = 160
    var diameter = Self.diameter
    /// Only where the background is not the one that was picked.
    var color: Color?

    var body: some View {
        Circle()
            .strokeBorder(color ?? AtlasDesign.Ink.primary, lineWidth: diameter * 5 / 38)
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }

    /// The same mark for the bar at the bottom, which only takes an image.
    static let icon: UIImage = {
        let side: CGFloat = 25, line = side * 5 / 38
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            context.cgContext.setLineWidth(line)
            context.cgContext.strokeEllipse(in: CGRect(x: line / 2, y: line / 2, width: side - line, height: side - line))
        }.withRenderingMode(.alwaysTemplate)
    }()
}
