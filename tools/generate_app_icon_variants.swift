import AppKit
import CoreImage
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 4 else {
    fatalError("Usage: generate_app_icon_variants source dark-output tinted-output")
}

let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
guard let source = NSImage(contentsOf: sourceURL),
      let sourceCG = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Could not load source app icon")
}

func writeVariant(to path: String, inverted: Bool) throws {
    let width = sourceCG.width
    let height = sourceCG.height
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    ) else { fatalError("Could not create icon context") }

    context.setFillColor(inverted ? CGColor.black : CGColor.white)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.interpolationQuality = .high
    context.draw(sourceCG, in: CGRect(x: 0, y: 0, width: width, height: height))

    guard var output = context.makeImage() else { fatalError("Could not render icon") }
    if inverted {
        guard let filter = CIFilter(name: "CIColorInvert") else { fatalError("Missing CIColorInvert") }
        filter.setValue(CIImage(cgImage: output), forKey: kCIInputImageKey)
        let ciContext = CIContext(options: [.workingColorSpace: colorSpace])
        guard let result = filter.outputImage,
              let invertedImage = ciContext.createCGImage(result, from: result.extent) else {
            fatalError("Could not invert icon")
        }
        output = invertedImage
    }

    let representation = NSBitmapImageRep(cgImage: output)
    guard let png = representation.representation(using: .png, properties: [:]) else {
        fatalError("Could not encode icon")
    }
    try png.write(to: URL(fileURLWithPath: path), options: .atomic)
}

try writeVariant(to: CommandLine.arguments[2], inverted: true)
try writeVariant(to: CommandLine.arguments[3], inverted: false)
