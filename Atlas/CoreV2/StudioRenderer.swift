import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import Vision

/// Turns a studio project into a picture on this device. The photo and its cutout never leave it.
struct StudioRenderer: Sendable {
    enum Failure: Error, Equatable { case unreadablePhoto, noPicture }

    /// The athlete without the background, as large as the photo. Nil when Vision finds nobody, or can't run here,
    /// such as in the simulator. The picture then shows every layer in front.
    @concurrent
    func cutout(of photo: Data) async throws -> Data? {
        guard let image = CIImage(data: photo, options: [.applyOrientationProperty: true]) else { throw Failure.unreadablePhoto }
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(ciImage: image)
        guard (try? handler.perform([request])) != nil, let result = request.results?.first, !result.allInstances.isEmpty,
              let mask = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) else { return nil }
        let blend = CIFilter.blendWithMask()
        blend.inputImage = image
        blend.backgroundImage = CIImage(color: .clear).cropped(to: image.extent)
        blend.maskImage = CIImage(cvPixelBuffer: mask)
        guard let output = blend.outputImage else { return nil }
        return CIContext().pngRepresentation(of: output, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// Photo, layers behind the athlete, the athlete, layers in front. The interface draws the layers, at the exact size of the format.
    /// With `behind` empty or no cutout the order still works.
    @concurrent
    func compose(photo: Data?, cutout: Data?, behind: CGImage?, front: CGImage?, format: StudioFormat, isTransparent: Bool = false) async throws -> Data {
        let size = CGSize(width: format.width, height: format.height), frame = CGRect(origin: .zero, size: size)
        var picture = CIImage(color: isTransparent ? .clear : .black).cropped(to: frame)
        func fill(_ data: Data) throws -> CIImage {
            guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]), !image.extent.isEmpty else { throw Failure.unreadablePhoto }
            // Fills the format and keeps the middle, the same for the photo and its cutout.
            let scale = max(size.width / image.extent.width, size.height / image.extent.height)
            let scaled = image.transformed(by: .init(scaleX: scale, y: scale))
            return scaled.transformed(by: .init(translationX: size.width / 2 - scaled.extent.midX, y: size.height / 2 - scaled.extent.midY)).cropped(to: frame)
        }
        if let photo { picture = try fill(photo).composited(over: picture) }
        if let behind { picture = CIImage(cgImage: behind).composited(over: picture) }
        if let cutout { picture = try fill(cutout).composited(over: picture) }
        if let front { picture = CIImage(cgImage: front).composited(over: picture) }
        guard let data = CIContext().pngRepresentation(of: picture.cropped(to: frame), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!) else { throw Failure.noPicture }
        return data
    }

    /// Draws one group of layers without a background, one point for each pixel.
    @MainActor
    func layers(_ format: StudioFormat, @ViewBuilder _ content: () -> some View) -> CGImage? {
        let renderer = ImageRenderer(content: content().frame(width: CGFloat(format.width), height: CGFloat(format.height)))
        renderer.scale = 1
        renderer.isOpaque = false
        return renderer.cgImage
    }

    /// JPEG for a story, without the place and time that a camera writes into a photo.
    @concurrent
    func jpeg(_ picture: Data, quality: Double = 0.85) async -> Data? {
        guard let image = CIImage(data: picture) else { return nil }
        let clean = image.settingProperties([:])
        return CIContext().jpegRepresentation(of: clean, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality])
    }
}

extension StudioFormat {
    var width: Int { size.width }
    var height: Int { size.height }
}

/// The photos of studio projects, one folder for each account.
struct StudioPhotos: Sendable {
    let account: UUID
    var directory = URL.applicationSupportDirectory

    private var folder: URL { directory.appending(path: "AtlasStudio/\(account.uuidString.lowercased())") }
    private func file(_ name: String) -> URL { folder.appending(path: (name as NSString).lastPathComponent) }

    /// Gives the name to keep in the project.
    func save(_ photo: Data) throws -> String {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString.lowercased() + ".image"
        try photo.write(to: file(name), options: [.atomic, .completeFileProtection])
        return name
    }

    /// Nil on another device, because photos stay on the one that took them.
    func read(_ name: String) -> Data? { try? Data(contentsOf: file(name)) }
    func remove(_ name: String) { try? FileManager.default.removeItem(at: file(name)) }
    func erase() { try? FileManager.default.removeItem(at: folder) }
}
