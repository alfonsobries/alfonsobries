import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// Builds a die-cut sticker from a photo: Vision lifts the subject, as "Copy
/// Subject" does in Photos, and the outline grows out of the cutout's alpha.
/// Without a clear subject the whole photo becomes a rounded sticker.
nonisolated enum StickerMaker {
    /// Plenty for a phone grid and a print.
    private static let outputSide: CGFloat = 1024
    /// Larger only costs time.
    private static let analysisSide: CGFloat = 2048
    private static let context = CIContext(options: [.cacheIntermediates: false])

    @concurrent static func make(from image: UIImage, liftSubject: Bool = true) async -> (data: Data, lifted: Bool)? {
        guard let prepared = image.prepared(longestSide: analysisSide, quality: 0.95), let photo = CIImage(data: prepared) else { return nil }
        let subject = liftSubject ? lift(from: photo) : nil
        let sticker = outlined(scaled(subject ?? rounded(scaled(photo, toFit: outputSide)), toFit: outputSide))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = context.pngRepresentation(of: sticker, format: .RGBA8, colorSpace: space) else { return nil }
        return (data, subject != nil)
    }

    private static func lift(from photo: CIImage) -> CIImage? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: photo)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let buffer = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: true)
        else { return nil }
        return atOrigin(CIImage(cvPixelBuffer: buffer))
    }

    private static func rounded(_ photo: CIImage) -> CIImage {
        let shape = CIFilter.roundedRectangleGenerator()
        shape.extent = photo.extent
        shape.radius = Float(min(photo.extent.width, photo.extent.height) * 0.08)
        shape.color = .white
        guard let mask = shape.outputImage else { return photo }
        return photo.applyingFilter("CIBlendWithAlphaMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask]).cropped(to: photo.extent)
    }

    private static func outlined(_ artwork: CIImage) -> CIImage {
        let border = max(6, (max(artwork.extent.width, artwork.extent.height) * 0.035).rounded())
        let padding = border * 2
        let canvas = CGRect(x: 0, y: 0, width: artwork.extent.width + padding * 2, height: artwork.extent.height + padding * 2)
        let placed = artwork.transformed(by: .init(translationX: padding, y: padding))

        // White only where the artwork is clearly opaque: Vision leaves faint
        // alpha in the background that must not grow an outline.
        let silhouette = alpha(placed, gain: 4, bias: -0.6).composited(over: CIImage(color: .clear).cropped(to: canvas)).cropped(to: canvas)
        let grown = silhouette.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: border]).cropped(to: canvas)
        // Blurring and thresholding again gives a smooth edge without a halo.
        let outline = alpha(grown.clampedToExtent().applyingGaussianBlur(sigma: border * 0.25).cropped(to: canvas), gain: 6, bias: -2.5).cropped(to: canvas)
        return placed.composited(over: outline).cropped(to: canvas)
    }

    private static func alpha(_ image: CIImage, gain: CGFloat, bias: CGFloat) -> CIImage {
        let none = CIVector(x: 0, y: 0, z: 0, w: 0)
        return image.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": none, "inputGVector": none, "inputBVector": none,
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: gain), "inputBiasVector": CIVector(x: 1, y: 1, z: 1, w: bias),
        ]).applyingFilter("CIColorClamp")
    }

    private static func scaled(_ image: CIImage, toFit side: CGFloat) -> CIImage {
        let factor = min(1, side / max(image.extent.width, image.extent.height))
        return factor == 1 ? image : atOrigin(image.transformed(by: .init(scaleX: factor, y: factor)))
    }

    private static func atOrigin(_ image: CIImage) -> CIImage { image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY)) }
}
