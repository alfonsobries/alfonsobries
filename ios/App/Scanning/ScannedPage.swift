import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

/// One sheet from the glass. The scan stays as it came, so cropping it or
/// turning it can always be undone.
nonisolated struct ScannedPage: Identifiable, @unchecked Sendable {
    let id = UUID()
    let dpi: Int
    let whole: URL
    /// Only the sheet, straightened, when it could be told from the glass.
    let cropped: URL?
    let wholePreview: UIImage
    let croppedPreview: UIImage?

    var isCropped: Bool
    var turns = 0

    var file: URL { isCropped ? cropped ?? whole : whole }
    var preview: UIImage { isCropped ? croppedPreview ?? wholePreview : wholePreview }

    private static let previewSide = 1600

    @concurrent static func read(_ data: Data, dpi: Int) async throws -> ScannedPage {
        let whole = ScanFiles.new("jpg")
        try data.write(to: whole, options: .completeFileProtectionUnlessOpen)
        guard let preview = thumbnail(whole, side: previewSide) else { throw ScanFailure.interrupted }
        let cropped = sheet(in: preview).flatMap { crop(whole, to: $0) }
        let croppedPreview = cropped.flatMap { thumbnail($0, side: previewSide) }
        return ScannedPage(dpi: dpi, whole: whole, cropped: croppedPreview == nil ? nil : cropped, wholePreview: UIImage(cgImage: preview), croppedPreview: croppedPreview.map { UIImage(cgImage: $0) }, isCropped: croppedPreview != nil)
    }

    static func thumbnail(_ url: URL, side: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: side] as CFDictionary)
    }

    /// The corners of the sheet, as fractions of the glass from the bottom left.
    struct Corners { let topLeft, topRight, bottomLeft, bottomRight: CGPoint }

    /// Where the sheet is, unless it takes the whole glass or it isn't clear.
    /// A simulator never finds it.
    private static func sheet(in image: CGImage) -> Corners? {
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        guard let found = request.results?.first, found.confidence > 0.8 else { return nil }
        let area = found.boundingBox.width * found.boundingBox.height
        guard (0.02 ... 0.93).contains(area) else { return nil }
        return Corners(topLeft: found.topLeft, topRight: found.topRight, bottomLeft: found.bottomLeft, bottomRight: found.bottomRight)
    }

    static func crop(_ url: URL, to sheet: Corners) -> URL? {
        guard let image = CIImage(contentsOf: url) else { return nil }
        func point(_ corner: CGPoint) -> CGPoint { CGPoint(x: corner.x * image.extent.width, y: corner.y * image.extent.height) }
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = image
        filter.topLeft = point(sheet.topLeft)
        filter.topRight = point(sheet.topRight)
        filter.bottomLeft = point(sheet.bottomLeft)
        filter.bottomRight = point(sheet.bottomRight)
        filter.crop = true
        guard let output = filter.outputImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let file = ScanFiles.new("jpg")
        let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        do { try CIContext().writeJPEGRepresentation(of: output, to: file, colorSpace: space, options: [quality: 0.9]) } catch { return nil }
        return file
    }

    /// The picture turned the way it is shown.
    @concurrent func image() async throws -> URL {
        guard turns % 4 != 0 else { return file }
        let copy = ScanFiles.new("jpg")
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let target = CGImageDestinationCreateWithURL(copy as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw ScanFailure.interrupted }
        // Said in the file, not in the dots: nothing is lost.
        let orientation: CGImagePropertyOrientation = [.up, .right, .down, .left][turns % 4]
        CGImageDestinationAddImageFromSource(target, source, 0, [kCGImagePropertyOrientation: orientation.rawValue, kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw ScanFailure.interrupted }
        return copy
    }

    /// Every page at its real size.
    @concurrent static func pdf(_ pages: [ScannedPage], name: String) async throws -> URL {
        let file = ScanFiles.named(name, "pdf")
        guard let context = CGContext(file as CFURL, mediaBox: nil, nil) else { throw ScanFailure.interrupted }
        for page in pages {
            try autoreleasepool {
                guard let provider = CGDataProvider(url: page.file as CFURL), let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { throw ScanFailure.interrupted }
                let scale = 72 / CGFloat(page.dpi)
                let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                let isTurned = page.turns % 2 != 0
                var box = CGRect(origin: .zero, size: isTurned ? size.turned : size)
                context.beginPage(mediaBox: &box)
                context.translateBy(x: box.midX, y: box.midY)
                context.rotate(by: -CGFloat(page.turns) * .pi / 2)
                context.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
                context.endPage()
            }
        }
        context.closePDF()
        return file
    }
}

/// Scans are personal: they live only until the app starts again.
nonisolated enum ScanFiles {
    private static let folder = FileManager.default.temporaryDirectory.appending(path: "scans")

    static func clean() { try? FileManager.default.removeItem(at: folder) }

    static func new(_ fileExtension: String) -> URL { named(UUID().uuidString, fileExtension) }

    static func named(_ name: String, _ fileExtension: String) -> URL {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: name).appendingPathExtension(fileExtension)
    }
}
