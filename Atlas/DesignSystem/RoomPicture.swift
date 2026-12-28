import SwiftUI
import Synchronization
import UIKit

/// The background as a small picture. Widgets use it as well.
enum RoomPicture {
    private static let made = Mutex<[String: UIImage]>([:])

    static func of(_ set: ColorSet, isGray: Bool) -> UIImage {
        made.withLock { made in
            let key = "\(set.rawValue) \(isGray)"
            if let known = made[key] { return known }
            let image = draw(isGray ? DotPalette.grayRoom : DotPalette(colors: set).room)
            made[key] = image
            return image
        }
    }

    private static func draw(_ room: (base: Tone, light: Tone, shade: Tone, cool: Tone)) -> UIImage {
        let size = CGSize(width: 120, height: 260), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.setFillColor(UIColor(room.base.color).cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            // Center and reach as shares of the page, the last light on top.
            for (tone, center, reach) in [(room.cool, CGPoint(x: 0, y: 1), CGSize(width: 0.9, height: 0.6)), (room.shade, CGPoint(x: 1, y: 0.14), CGSize(width: 0.8, height: 0.6)), (room.light, .zero, CGSize(width: 0.9, height: 0.6))] {
                let color = UIColor(tone.color)
                // Falls off softly at both ends, so no light has a visible edge.
                let steps = (0...12).map { Double($0) / 12 }, colors = steps.map { color.withAlphaComponent(1 - $0 * $0 * (3 - 2 * $0)).cgColor }
                guard let light = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: steps.map { CGFloat($0) }) else { continue }
                context.saveGState()
                context.translateBy(x: center.x * size.width, y: center.y * size.height)
                context.scaleBy(x: reach.width * size.width, y: reach.height * size.height)
                context.drawRadialGradient(light, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
                context.restoreGState()
            }
        }
    }
}
